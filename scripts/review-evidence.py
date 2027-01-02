"""Print a private reviewer checklist. Never decide merge eligibility."""

import json
import re
import subprocess
import sys

REPO = "thejrose1984/atmos-iac-catalog"


def get(path):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/{path}"]))


def snapshot(pr):
    head = pr["head"]["sha"]
    if not all(re.fullmatch("[0-9a-f]{40}", s) for s in (head, pr["base"]["sha"])):
        raise ValueError
    return (head, pr["base"]["sha"], pr["draft"], pr["state"],
            (pr["head"]["repo"] or {}).get("full_name"), pr["user"]["login"])


def result(runs, sha, name, source):
    matches = [r for r in runs if r["head_sha"] == sha and r["name"] == name
               and r["app"]["slug"] == source]
    if len(matches) != 1:
        return "ambiguous" if matches else "missing"
    run = matches[0]
    if run["status"] != "completed":
        return "pending"
    outcome = run["conclusion"]
    output = run["output"]
    detail = (output["title"] or "") + " " + (output["summary"] or "")
    if name == "CodeQL" and "/language:actions" in detail and "not found" in detail:
        return "Actions comparison missing"
    if name == "CodeRabbit":
        if re.search(r"rate.limit|quota", detail, re.I):
            return "limited"
        if outcome == "success" and "Result: Success - Review completed" not in detail:
            return "completion unconfirmed"
    return outcome if outcome in {"success", "failure", "neutral", "skipped",
                                  "cancelled", "timed_out"} else "incomplete"


WORKFLOWS = {"lint": "validate", "engines-passed": "validate",
             "run-trivy": "scan", "review-pr": "ai"}


def action_result(runs, workflows, sha, job, number):
    checks = [r for r in runs if r["head_sha"] == sha and r["name"] == job]
    if any(r["app"]["slug"] != "github-actions" for r in checks):
        return "untrusted", []
    path = f".github/workflows/{WORKFLOWS[job]}.yml"
    candidates = [w for w in workflows if w["path"] == path and w["head_sha"] == sha
                  and w["event"] == "pull_request"]
    repeated = len(candidates) > 1 or len(checks) > 1
    if not candidates:
        return "untrusted" if checks else "missing", []
    if any(type(w["run_number"]) is not int or w["run_number"] < 1 for w in candidates):
        return "ambiguous", []
    if (len({w["workflow_id"] for w in candidates}) != 1
            or len({w["run_number"] for w in candidates}) != len(candidates)
            or len({w["check_suite_id"] for w in candidates}) != len(candidates)):
        return "ambiguous", []
    history = []
    for w in sorted(candidates, key=lambda w: w["run_number"]):
        prs = [pr["number"] for pr in w["pull_requests"]]
        # GitHub can omit PR links for deleted branches. Never infer ordering
        # across PRs when more than one suite needs disambiguation.
        if (prs or repeated) and prs != [int(number)]:
            return "ambiguous", history
        suite = [r for r in checks if r["check_suite"]["id"] == w["check_suite_id"]]
        if len(suite) > 1:
            return "ambiguous", history
        if suite:
            checks.remove(suite[0])
        outcome = result(suite, sha, job, "github-actions")
        if w["status"] != "completed" and outcome in {"success", "skipped", "missing"}:
            outcome = "pending"
        history.append(f'  {job} run {int(w["id"])} {outcome}')
    return ("untrusted" if checks else outcome), history


def report(number, read=get):
    path = f"pulls/{number}"
    before = snapshot(read(path))
    sha, base, draft, state, repo, author = before
    checks = read(f"commits/{sha}/check-runs?per_page=100")
    runs = checks["check_runs"]
    actions = read(f"actions/runs?head_sha={sha}&per_page=100")
    workflows = actions["workflow_runs"]
    if len(workflows) != actions["total_count"]:
        raise ValueError
    if len(runs) != checks["total_count"] or snapshot(read(path)) != before:
        raise ValueError
    excluded = draft or repo != REPO or author == "dependabot[bot]"
    lines = [f"{REPO} #{number} {sha} (check signals only)", f"Base {base}"]
    for job in WORKFLOWS:
        outcome, history = action_result(runs, workflows, sha, job, number)
        expected = "skipped" if job == "review-pr" and excluded else "success"
        lines.append(f"{job} {outcome}" + (" — HOLD" if outcome != expected else ""))
        if len(history) > 1:
            lines.extend(history)
    rabbit = result(runs, sha, "CodeRabbit", "coderabbitai")
    codeql = result(runs, sha, "CodeQL", "github-advanced-security")
    lines.extend([f"CodeRabbit {rabbit}", f"CodeQL {codeql}"])
    if draft or state != "open" or not repo:
        lines.append("HOLD — draft, closed or unavailable source")
    if excluded or rabbit != "success" or codeql != "success" or any("HOLD" in s for s in lines):
        lines.append("Fallback — independently inspect the full diff and workflow audit")
    lines.append("Verify run provenance, signatures, findings and D10 human review manually")
    return "\n".join(lines)


if __name__ == "__main__":
    if len(sys.argv) != 2 or not re.fullmatch("[1-9][0-9]*", sys.argv[1]):
        sys.exit("Usage: python3 scripts/review-evidence.py PR_NUMBER")
    try:
        print(report(sys.argv[1]))
    except (OSError, subprocess.CalledProcessError, KeyError, TypeError, ValueError):
        sys.exit("HOLD — changed or incomplete evidence. Refresh and inspect GitHub.")
