# Exercise the actual required step offline, without GitHub or Docker.
def test_engines_gate():
    jobs = yaml.decode(fs.read_file(".github/workflows/validate.yml"))["jobs"]
    gate = jobs["engines-passed"]
    isolated = jobs["eks-isolated"]
    if gate.get("if") != "always()" or sorted(gate["needs"]) != ["eks-isolated", "test-engines"]:
        fail("engines-passed must run after both matrices, including failures")
    if sorted(isolated["strategy"]["matrix"]["engine"]) != ["opentofu", "terraform"]:
        fail("both isolated engines are required")
    probe = [s for s in isolated["steps"] if s.get("id") == "probe"][0]
    if probe["env"]["ENGINE"] != "${{ matrix.engine }}" or "if" in probe or probe.get("continue-on-error", False):
        fail("each isolated probe must run for its own engine")
    if "atmos catalog eks-isolated" not in probe["run"]:
        fail("the marker must come from the real isolation command")
    tmp = fs.mkdtemp()
    defer(fs.remove, tmp, recursive = True)
    for engine in ["opentofu", "terraform"]:
        if isolated["outputs"][engine] != "${{ steps.probe.outputs." + engine + " }}":
            fail("missing distinct probe output for " + engine)
        # Substitute only the expensive probe. A failure must write nothing.
        for stub in ["true", "false"]:
            path = tmp + "/" + engine + stub
            fs.write_file(path, "")
            result = exec.run(["env", "-i", "ENGINE=" + engine, "GITHUB_OUTPUT=" + path,
                               "bash", "-e", "-c", probe["run"].replace("atmos catalog eks-isolated", stub)],
                              check = False, output = "capture")
            expected_output = engine + "=success" if stub == "true" else ""
            if (result.exit_code == 0) != (stub == "true") or fs.read_file(path).strip() != expected_output:
                fail("incorrect completion marker for " + engine)
    for job in [gate, isolated, jobs["test-engines"]]:
        if job.get("continue-on-error", False):
            fail("required jobs cannot tolerate failures")

    step = gate["steps"][0]
    expected = {
        "TESTS": "${{ needs.test-engines.result }}",
        "EKS": "${{ needs.eks-isolated.result }}",
        "TERRAFORM": "${{ needs.eks-isolated.outputs.terraform }}",
        "OPENTOFU": "${{ needs.eks-isolated.outputs.opentofu }}",
    }
    if step["env"] != expected or "if" in step or step.get("continue-on-error", False):
        fail("required gate must check both results and both probe outputs unconditionally")

    # Force each individual input off success with all siblings green.
    for key in expected:
        for value in ["success", "failure", "cancelled", "skipped", "", "unexpected"]:
            env = [k + "=" + (value if k == key else "success") for k in expected]
            result = exec.run(["env", "-i", "GITHUB_STEP_SUMMARY=/dev/null"] + env +
                              ["bash", "-e", "-c", step["run"]], check = False, output = "capture")
            if (result.exit_code == 0) != (value == "success"):
                fail("incorrect engines-passed result for " + key + "=" + value)
    print("Engine gate tests passed")

test_engines_gate()
