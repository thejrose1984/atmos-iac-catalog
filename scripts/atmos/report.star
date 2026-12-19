# Shared runner for the catalog's custom commands (.atmos.d/commands.yaml).
#
# run_checks(title, checks) runs each check under a header in the log (the
# command's step is already one collapsible group in GitHub Actions, and groups
# don't nest), then writes one job-summary section: a table of results and, for each
# failure, the tail of its output. In GitHub Actions the summary lands in the
# job's Summary tab (atmos.yaml: ci.summary); run locally, nothing is written.
# It fails the command if any check failed, after running them all, so one
# failure doesn't hide the others.
#
# A check is a dict: {"name": "...", "argv": [...]}, plus optional
# "allow": [exit codes that still count as a pass].

_TAIL = 60

def _tail(text, n):
    lines = text.rstrip("\n").split("\n")
    if len(lines) > n:
        lines = ["... (" + str(len(lines) - n) + " lines above; see the job log)"] + lines[-n:]
    return "\n".join(lines)

def _run(check):
    print("\n▶ " + check["name"] + ": " + " ".join(check["argv"]))
    r = exec.run(check["argv"], check = False, output = "capture")
    if r.stdout:
        print(r.stdout.rstrip("\n"))
    if r.stderr:
        print(r.stderr.rstrip("\n"))
    return r

def run_checks(title, checks, note = ""):
    rows = []
    failures = []
    for c in checks:
        r = _run(c)
        ok = r.exit_code == 0 or r.exit_code in c.get("allow", [])
        rows.append("| " + c["name"] + " | " + ("✅ pass" if ok else "❌ fail (exit " + str(r.exit_code) + ")") + " |")
        if not ok:
            failures.append((c, r))

    md = ["## " + title, "", "| Check | Result |", "|---|---|"] + rows + [""]
    for c, r in failures:
        out = (r.stdout or "") + (r.stderr or "")
        md += [
            "<details><summary>❌ " + c["name"] + ": output</summary>",
            "",
            "```text",
            _tail(out, _TAIL),
            "```",
            "",
            "</details>",
            "",
        ]
    if note:
        md += [note, ""]
    if not ci.context.local:
        ci.summary("\n".join(md))

    if failures:
        fail(title + ": " + ", ".join([c["name"] for c, _ in failures]) + " failed")
    print(title + ": all " + str(len(checks)) + " checks passed")

# The OPA policy checks, shared by `atmos catalog lint` and `policy` (ADR 0001, D6).
POLICY_CHECKS = [
    {"name": "OPA policy tests", "argv": ["opa", "test", "stacks/schemas/opa"]},
    {"name": "workflow rule (check-workflows.sh)", "argv": ["./scripts/check-workflows.sh"]},
    {"name": "stack policy", "argv": ["./scripts/policy.sh", "stacks"]},
    {"name": "address plan (no overlapping networks)", "argv": ["./scripts/policy.sh", "cidrs"]},
    {"name": "stack policy tests", "argv": ["./scripts/test-policy.sh"]},
    {"name": "exceptions files", "argv": ["./scripts/policy.sh", "exceptions"]},
    {"name": "control catalog", "argv": ["./scripts/policy.sh", "controls"]},
    {"name": "CIS mappings", "argv": ["./scripts/policy.sh", "cis"]},
    {"name": "compliance matrix is current", "argv": ["./scripts/policy.sh", "matrix", "--check"]},
]

# report(title, check): one check whose whole output is the report (drift),
# shown in the summary in a code block whether it passes or not.
def report(title, check):
    r = _run(check)
    ok = r.exit_code == 0
    md = ["## " + title, "", ("✅ " if ok else "❌ ") + check["name"] + ("" if ok else " (exit " + str(r.exit_code) + ")"), "", "```text", _tail((r.stdout or "") + (r.stderr or ""), 200), "```", ""]
    if not ci.context.local:
        ci.summary("\n".join(md))
    if not ok:
        fail(title + ": " + check["name"] + " exited " + str(r.exit_code))
