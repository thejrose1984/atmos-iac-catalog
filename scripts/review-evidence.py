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


def report(number, read=get):
    path = f"pulls/{number}"
    before = snapshot(read(path))
    sha, base, draft, state, repo, author = before
    checks = read(f"commits/{sha}/check-runs?per_page=100")
    runs = checks["check_runs"]
    if len(runs) != checks["total_count"] or snapshot(read(path)) != before:
        raise ValueError
    excluded = draft or repo != REPO or author == "dependabot[bot]"
    lines = [f"{REPO} #{number} {sha} (check signals only)", f"Base {base}"]
    for job in ("lint", "engines-passed", "run-trivy", "review-pr"):
        outcome = result(runs, sha, job, "github-actions")
        expected = "skipped" if job == "review-pr" and excluded else "success"
        lines.append(f"{job} {outcome}" + (" — HOLD" if outcome != expected else ""))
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
