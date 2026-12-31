# Both Floci jobs apply the same policy-checked binary plans and check for drift.
def smoke(isolated = False):
    stack = "ci-use1-floci"
    backend = "aws/tfstate-backend"
    # The other components, in deploy order, and the
    # fixture with the roles aws/eks gives access to.
    owned = ["aws/network", "test-adopter-roles"]
    tmp = exec.run(["mktemp", "-d"], output = "capture").stdout.strip()

    # Atmos writes a backend only when told to (atmos.yaml); the state
    # backend's own first plan and apply have nowhere else to keep state.
    s3 = ["env", "ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE=true"]

    def planfile(component, name):
        return ["atmos", "terraform", "generate", "planfile", component, "-s", stack,
                "--format", "json", "--file", tmp + "/" + name + ".json"]

    # Keep the binary in the private smoke directory. Only show reads
    # it for policy, and only a successful check reaches apply.
    def checked_apply(component, prefix, name, args):
        binary = tmp + "/" + name + ".tfplan"
        document = tmp + "/" + name + ".json"
        scope = [component, "-s", stack]
        return [
            ("plan " + name, prefix + ["atmos", "terraform", "plan"] + scope + ["-out=" + binary, "--", "-input=false"] + args),
            ("export " + name, prefix + ["bash", "-c", 'exec atmos terraform show "$1" -s "$2" -- -json "$3" > "$4"',
                                        "show", component, stack, binary, document]),
            ("check " + name, ["./scripts/policy.sh", "plan", component, document]),
            ("apply " + name, prefix + ["atmos", "terraform", "apply"] + scope + ["--planfile", binary, "--", "-input=false"]),
        ]

    def deploy(component):
        return checked_apply(component, s3, component.replace("/", "-"), []) + [
            ("second plan " + component, s3 + planfile(component, "replan")),
            ("second plan has no changes " + component, ["./scripts/policy.sh", "replan", component, tmp + "/replan.json"]),
        ]

    # The bootstrap (D2, docs/bootstrap.md), then every other component
    # keeps its state in the bucket (D7). Each step needs the one before.
    # Floci starts empty, so first clear what an earlier run generated.
    bootstrap = [
        ("clear an earlier run " + backend,
         ["rm", "-rf", "components/terraform/aws/tfstate-backend/backend.tf.json",
          "components/terraform/aws/tfstate-backend/.terraform",
          "components/terraform/aws/tfstate-backend/terraform.tfstate.d"]),
    ] + checked_apply(backend, [], "backend", []) + [
        # -reconfigure (atmos.yaml) would drop the local state instead of moving it.
        ("move state into the bucket " + backend,
         s3 + ["ATMOS_COMPONENTS_TERRAFORM_INIT_RUN_RECONFIGURE=false", "atmos", "terraform", "init", backend, "-s", stack,
               "--", "-migrate-state", "-force-copy", "-input=false"]),
        ("second plan " + backend, s3 + planfile(backend, "replan")),
        ("second plan has no changes " + backend, ["./scripts/policy.sh", "replan", backend, tmp + "/replan.json"]),
    ]
    before_eks = bootstrap + [step for c in owned for step in deploy(c)]
    # Only on empty Floci state. Resolve the issuer before planning
    # any namespace role, then check the full untargeted plan.
    oidc = "-target=aws_iam_openid_connect_provider.cluster"
    steps = before_eks + checked_apply("aws/eks", s3, "issuer", [oidc]) + deploy("aws/eks")

    prefix = ["env", "-u", "ATMOS_STACKS_INCLUDED_PATHS"]
    if isolated:
        # Select the overlay only for this run, including state lookups and teardown.
        prefix = ["env", "ATMOS_STACKS_INCLUDED_PATHS=ci/eks-isolated.yaml"]
        steps.append(("pod isolation", ["./scripts/eks-isolated.sh", "probe", tmp]))

    failed = []
    if isolated and exec.run(prefix + ["./scripts/eks-isolated.sh", "prepare", tmp], check = False).exit_code != 0:
        failed.append("image preload or firewall")
    else:
        up = ["atmos", "emulator", "up", "aws", "-s", stack]
        for label, cmd in [("emulator up", up)] + steps:
            if exec.run(prefix + cmd, check = False).exit_code != 0:
                failed.append(label)
                break
        # Always stop the emulator, pass or fail.
        exec.run(prefix + ["atmos", "emulator", "down", "aws", "-s", stack], check = False)
    exec.run(["rm", "-rf", "--", tmp])
    if isolated and not ci.context.local:
        ci.summary("## Isolated EKS on Floci\n\n" + ("Failed at " + failed[0] if failed else "Pod reached Floci and the runner rejected public egress."))
    if failed:
        fail("smoke failed: " + ", ".join(failed))
