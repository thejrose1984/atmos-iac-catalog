# Run the actual gate steps offline. No GitHub, Docker or cloud access.
def check_gate(job, needs, results, markers, tmp, publishes = False):
    if job.get("if") != "always()" or sorted(job["needs"]) != sorted(needs):
        fail("a gate must run after every dependency, including failures")
    step = job["steps"][0]
    expected = dict(results)
    expected.update(markers)
    if step["env"] != expected or "if" in step or job.get("permissions") != {}:
        fail("gate must check the expected results and checkout SHAs unconditionally")
    sha = "a" * 40
    good = {key: "success" if key in results else sha for key in expected}
    good["GITHUB_SHA"] = sha
    path = tmp + "/gate"
    for key in good:
        for value in [good[key], "failure", "cancelled", "skipped", "", "b" * 40, "unexpected"]:
            fs.write_file(path, "")
            env = [k + "=" + (value if k == key else good[k]) for k in good]
            result = exec.run(["env", "-i", "GITHUB_STEP_SUMMARY=/dev/null", "GITHUB_OUTPUT=" + path] + env +
                              ["bash", "-e", "-c", step["run"]], check = False, output = "capture")
            success = value == good[key]
            output = "tested_sha=" + sha if publishes and success else ""
            if (result.exit_code == 0) != success or fs.read_file(path).strip() != output:
                fail("incorrect gate decision or output for " + key + "=" + value)
            fs.remove(path)

def matrix_outputs(job, name, tmp, head):
    if job["strategy"]["fail-fast"] or sorted(job["strategy"]["matrix"]["engine"]) != ["opentofu", "terraform"]:
        fail("both engines must run independently")
    steps = {s["id"]: s for s in job["steps"] if "id" in s}
    complete = steps["complete"]
    condition = "steps.smoke.outcome == 'success'"
    if name == "test-engines":
        if steps["fixture"]["run"] != "atmos catalog test":
            fail("fixture command missing")
        condition = "steps.fixture.outcome == 'success' && " + condition
    if steps["smoke"]["run"] != "atmos catalog smoke" or complete.get("if") != condition:
        fail("only completed tests can publish a matrix result")
    if complete["env"]["INDEX"] != "${{ strategy.job-index }}":
        fail("each matrix leg must use its own index")
    markers = {}
    for i in range(4):
        key = "leg_" + str(i)
        if job["outputs"][key] != "${{ steps.complete.outputs." + key + " }}":
            fail("missing matrix output " + key)
        path = tmp + "/completion"
        fs.write_file(path, "")
        exec.run(["env", "-i", "INDEX=" + str(i), "GITHUB_OUTPUT=" + path, "bash", "-e", "-c", complete["run"]])
        if fs.read_file(path).strip() != key + "=" + head:
            fail("wrong matrix completion marker " + key)
        fs.remove(path)
        markers[key.upper()] = "${{ needs." + name + ".outputs." + key + " }}"
    return markers

def test_engines_gate():
    jobs = yaml.decode(fs.read_file(".github/workflows/validate.yml"))["jobs"]
    workflow = yaml.decode(fs.read_file(".github/workflows/smoke.yml"))
    smoke = workflow["jobs"]
    if jobs["floci-smoke"] != {"name": "floci", "uses": "./.github/workflows/smoke.yml"}:
        fail("smoke must be a local same-commit call without forwarded secrets")
    if workflow["on"].keys() != ["workflow_call"] or workflow["permissions"] != {"contents": "read"}:
        fail("smoke must be a read-only reusable workflow")
    published = workflow["on"]["workflow_call"]["outputs"]["tested_sha"]["value"]
    returned = smoke["smoke-passed"]["outputs"]["tested_sha"]
    if published != "${{ jobs.smoke-passed.outputs.tested_sha }}" or returned != "${{ steps.gate.outputs.tested_sha }}":
        fail("integration must consume the checkout verified by the smoke aggregate")
    for job in [jobs["engines-passed"], jobs["integration-passed"], jobs["test-engines"],
                jobs["eks-isolated"], smoke["smoke"], smoke["smoke-passed"]]:
        if job.get("continue-on-error", False) or any([s.get("continue-on-error", False) for s in job["steps"]]):
            fail("no job or step in either gate may tolerate failures")

    matrix = jobs["test-engines"]["strategy"]["matrix"]
    tracks = smoke["smoke"]["strategy"]["matrix"]
    for job in [jobs["test-engines"], smoke["smoke"], jobs["eks-isolated"]]:
        if job["env"]["ATMOS_COMPONENTS_TERRAFORM_COMMAND"] != "${{ matrix.engine == 'opentofu' && 'tofu' || 'terraform' }}":
            fail("the matrix engine must select the actual CLI")
    if sorted(matrix.keys()) != ["atmos", "engine", "include"] or sorted(tracks.keys()) != ["engine", "include", "track"]:
        fail("unexpected matrix axis or exclusion")
    pins = yaml.decode(fs.read_file("atmos.yaml"))["version"]
    use = pins["use"]
    floor = pins["constraint"]["require"].replace(">= ", "")
    default = yaml.decode(fs.read_file(".github/actions/setup-atmos/action.yml"))["inputs"]["image"]["default"]
    if matrix["atmos"] != [use, floor] or matrix["include"][0] != {"atmos": use, "image": default}:
        fail("test-engines must use the configured pins and default image")
    if len(matrix["include"]) != 2 or matrix["include"][1]["atmos"] != floor or (":" + floor + "@sha256:") not in matrix["include"][1]["image"]:
        fail("the validation floor must use its own image")
    if tracks["track"] != ["use", "floor"] or tracks["include"] != [dict(matrix["include"][1], track = "floor")]:
        fail("smoke must use the pinned default and the same floor as validation")
    setup = [s for s in smoke["smoke"]["steps"] if s.get("uses") == "./.github/actions/setup-atmos"]
    if [s["if"] for s in setup] != ["matrix.track == 'use'", "matrix.track == 'floor'"]:
        fail("both smoke tracks require setup")
    if "with" in setup[0] or setup[1]["with"]["image"] != "${{ matrix.image }}":
        fail("smoke installers must select the default and pinned floor respectively")
    smoke_step = [s for s in smoke["smoke"]["steps"] if s.get("id") == "smoke"][0]
    for step in [setup[1], smoke_step]:
        if step["env"]["ATMOS_VERSION_USE"] != "${{ matrix.atmos }}":
            fail("the floor must not switch to use")

    isolated = jobs["eks-isolated"]
    if isolated["strategy"] != {"fail-fast": False, "matrix": {"engine": ["terraform", "opentofu"]}}:
        fail("both isolated engines are required")
    probe = [s for s in isolated["steps"] if s.get("id") == "probe"][0]
    if probe["env"]["ENGINE"] != "${{ matrix.engine }}" or "if" in probe or "atmos catalog eks-isolated" not in probe["run"]:
        fail("each isolated probe must run for its own engine")
    tmp = fs.mkdtemp()
    defer(fs.remove, tmp, recursive = True)
    head = exec.run(["git", "rev-parse", "HEAD"], output = "capture").stdout.strip()
    eks = {}
    for engine in ["opentofu", "terraform"]:
        if isolated["outputs"][engine] != "${{ steps.probe.outputs." + engine + " }}":
            fail("missing distinct probe output for " + engine)
        eks[engine.upper()] = "${{ needs.eks-isolated.outputs." + engine + " }}"
        for stub in ["true", "false"]:
            path = tmp + "/" + engine + stub
            fs.write_file(path, "")
            result = exec.run(["env", "-i", "ENGINE=" + engine, "GITHUB_OUTPUT=" + path,
                               "bash", "-e", "-c", probe["run"].replace("atmos catalog eks-isolated", stub)],
                              check = False, output = "capture")
            if (result.exit_code == 0) != (stub == "true") or fs.read_file(path).strip() != (engine + "=" + head if stub == "true" else ""):
                fail("incorrect completion marker for " + engine)

    original = matrix_outputs(jobs["test-engines"], "test-engines", tmp, head)
    original.update(eks)
    check_gate(jobs["engines-passed"], ["test-engines", "eks-isolated"],
               {"TESTS": "${{ needs.test-engines.result }}", "EKS": "${{ needs.eks-isolated.result }}"}, original, tmp)
    check_gate(smoke["smoke-passed"], ["smoke"], {"SMOKE": "${{ needs.smoke.result }}"},
               matrix_outputs(smoke["smoke"], "smoke", tmp, head), tmp, publishes = True)
    eks["TESTED"] = "${{ needs.floci-smoke.outputs.tested_sha }}"
    check_gate(jobs["integration-passed"], ["floci-smoke", "eks-isolated"],
               {"SMOKE": "${{ needs.floci-smoke.result }}", "EKS": "${{ needs.eks-isolated.result }}"}, eks, tmp)
    print("Engine, smoke and integration gate tests passed")

test_engines_gate()
