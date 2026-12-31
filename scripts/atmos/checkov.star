# Unlike report.star, never echo either child's output, even on failure.
# Both Helmfile diagnostics and Checkov JSON can contain entire manifests.
def _report(message, level):
    print(message)
    if not ci.context.local:
        ci.summary("## Checkov (advisory)\n\n" + message + "\n")
        ci.annotate(level, message)

def _incomplete(reason):
    message = "Checkov incomplete: " + reason
    _report(message, "warning")
    fail(message)

# This chart emits one JSON object per YAML document. Reject unexpected
# content, including malformed tails that Checkov might silently ignore.
def _inventory(text):
    objects = []
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or line == "---":
            continue
        obj = json.decode(line, default = None)
        if type(obj) != "dict" or not obj.get("apiVersion") or type(obj.get("metadata")) != "dict":
            return None
        kind, name = obj.get("kind"), obj["metadata"].get("name")
        if type(kind) != "string" or type(name) != "string" or not kind or not name:
            return None
        objects.append(kind + "/" + name)
    return sorted(objects)

def _scan(tmp, env, name, text, count):
    path = tmp + "/" + name + ".yaml"
    fs.write_file(path, text)
    scan = exec.run(env + [
        tmp + "/venv/bin/checkov", "-f", path, "--framework", "kubernetes", "-o", "json",
        "--skip-download", "--skip-results-upload", "--download-external-modules", "false",
    ], working_directory = tmp, check = False, output = "capture")
    if scan.exit_code not in [0, 1]:
        _incomplete(name + " scanner execution failed")
    report = json.decode(scan.stdout, default = None)
    if type(report) != "dict" or report.get("check_type") != "kubernetes":
        _incomplete(name + " missing or invalid scanner report")
    summary, results = report.get("summary"), report.get("results")
    if type(summary) != "dict" or type(results) != "dict":
        _incomplete(name + " invalid scanner summary")
    if summary.get("parsing_errors") != 0 or results.get("parsing_errors") != []:
        _incomplete(name + " scanner parse error")
    if summary.get("resource_count") != count or summary.get("skipped") != 0 or results.get("skipped_checks") != []:
        _incomplete(name + " resource count mismatch or skipped checks")
    passed, failed = results.get("passed_checks"), results.get("failed_checks")
    if type(passed) != "list" or type(failed) != "list" or not (passed or failed):
        _incomplete(name + " no usable check results")
    if summary.get("passed") != len(passed) or summary.get("failed") != len(failed) or scan.exit_code != (1 if failed else 0):
        _incomplete(name + " inconsistent scanner result or exit status")
    ids = []
    for finding in passed + failed:
        rule = finding.get("check_id") if type(finding) == "dict" else None
        if type(rule) != "string" or not (rule.startswith("CKV_K8S_") or rule.startswith("CKV2_K8S_")) or not rule.split("_", 2)[2].isdigit():
            _incomplete(name + " invalid check ID")
        ids.append(rule)
    return sorted(ids[:len(passed)]), sorted(ids[len(passed):])

def pilot():
    for tool in ["helm", "helmfile", "jq", "uv"]:
        if not exec.which(tool):
            _incomplete("missing " + tool)
    tmp = fs.mkdtemp()
    defer(fs.remove, tmp, recursive = True)
    # The Aqua archive for 3.4.20 returns 404. No source builds or unpinned
    # wheels. Complete setup before rendering anything into this directory.
    uv = ["uv", "--no-config", "--no-python-downloads"]
    if exec.run(uv + ["venv", "--python", "3.12", tmp + "/venv"], check = False, output = "capture").exit_code:
        _incomplete("could not create a Python 3.12 environment")
    install = exec.run(uv + [
        "pip", "install", "--python", tmp + "/venv/bin/python", "--only-binary", ":all:",
        "--require-hashes", "-r", "scripts/atmos/checkov.txt",
    ], check = False, output = "capture")
    if install.exit_code or not fs.exists(tmp + "/venv/bin/checkov"):
        _incomplete("locked Checkov wheel installation failed")
    # Isolate the generated Atmos varfile, Helm caches and scanner config.
    env = ["env", "-i", "PATH=" + os.getenv("PATH"), "HOME=" + tmp, "TMPDIR=" + tmp]
    exec.run(["cp", "-R", "components/helmfile/k8s", tmp + "/k8s"], output = "capture")
    render = exec.run(env + [
        "ATMOS_VERSION_USE=" + os.getenv("ATMOS_VERSION_USE", ""),
        "ATMOS_TELEMETRY_ENABLED=false", "ATMOS_COMPONENTS_HELMFILE_BASE_PATH=" + tmp,
        "KUBECONFIG=/dev/null", "atmos", "helmfile", "template", "k8s/eks-auto-mode", "-s", "ci-use1-test",
    ], check = False, output = "capture")
    if render.exit_code:
        _incomplete("Helmfile render failed")
    objects = _inventory(render.stdout)
    if objects == None:
        _incomplete("malformed render")
    if not objects:
        _incomplete("empty render")
    if objects != [
        "ConfigMap/amazon-vpc-cni", "NodeClass/catalog", "NodePool/catalog-general",
        "NodePool/catalog-system", "StorageClass/catalog-gp3", "VolumeSnapshotClass/catalog-ebs",
    ]:
        _incomplete("unexpected or missing objects across the two releases")

    # Exercise the real scanner separately. This Pod never goes to Helm or a cluster.
    pod = json.encode({"apiVersion": "v1", "kind": "Pod", "metadata": {"name": "probe"},
                       "spec": {"containers": [{"name": "test", "image": "busybox:latest", "securityContext": {"privileged": True}}]}})
    if _inventory("---\n") != [] or _inventory(pod + "\n---\n{") != None:
        _incomplete("input validation self-test failed")
    _, probe = _scan(tmp, env, "probe", pod, 1)
    if "CKV_K8S_16" not in probe:
        _incomplete("privileged Pod self-test missed CKV_K8S_16")

    passed, failures = _scan(tmp, env, "fixture", render.stdout, len(objects))
    message = "Two releases, six objects. Passed " + str(len(passed)) + " (" + ", ".join(passed) + ")."
    message += " Failed " + str(len(failures)) + (" (" + ", ".join(failures) + ")" if failures else "") + "."
    message += " Object count does not imply rule coverage. Privileged Pod probe detected CKV_K8S_16."
    _report(message, "warning" if failures else "notice")
