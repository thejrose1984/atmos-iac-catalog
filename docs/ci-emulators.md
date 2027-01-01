# CI on the emulators

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decision D7. The ADR records the decisions: no live cloud accounts, a
workflow rule that enforces it, emulator wiring and state in stack
configuration, both engines on every PR, and the emulator end-to-end run as
the release gate. This note keeps the reasoning and the per-emulator
detail. It can change as the components are built, but a change that
contradicts D7 needs a new ADR.

## Staging separate validation and integration checks

[Issue #87](https://github.com/thejrose1984/atmos-iac-catalog/issues/87)
splits the work in stages. During comparison, a pull request (including
a Release Please PR) or a push to main starts one `validate` run.

| Check | Evidence | During staging |
|---|---|---|
| `engines-passed` | Four `test-engines` jobs each run fixture tests **and** smoke. Both isolated EKS probes also run. | Required, same name and dependencies |
| `floci-smoke` | Calls [smoke.yml](../.github/workflows/smoke.yml) at the caller commit. Four fresh runners execute socket-free `atmos catalog smoke` independently of the fixtures. | Comparison only |
| `integration-passed` | Requires the called workflow's successful `smoke-passed` output and both original EKS probes. | Candidate check, no ruleset change |

This temporarily costs four extra smoke runs. No extra job gets the socket.
Both matrices cover Terraform and OpenTofu at the setup action's pinned
default (`version.use`) and the pinned floor. Each job has its original
timeout. The reusable workflow has only `workflow_call`, reads contents,
and receives no forwarded secrets. Its two conditional setup steps and
the local workflow call add three low-severity, high-confidence
`self-repository` locations to the advisory audit. Review them as code
from the same commit. Neither Checkov nor zizmor feeds either gate.

`needs` is local to a workflow. The caller depends on the call job,
which receives a single SHA only after the called workflow has checked
four distinct matrix outputs. Each producer records the actual checkout
from `git rev-parse HEAD` after its commands succeed. Compare against
`GITHUB_SHA` (the tested merge commit on a PR, the pushed commit on
main). For review, also match the run's head SHA to the current PR head.
No lookup by branch, latest run, cache, artifact or PR number is involved.
The gates run with `always()`, no token permissions, and reject a missing
marker, wrong checkout or non-success result. Run
`atmos scripts/atmos/test-engines-gate.star` to exercise the actual steps.

### Cutover and rollback

1. Keep all current requirements. Verify both aggregates and all underlying
   steps on the exact staging PR, then main and a normal Release Please
   PR. Compare the four smoke results, second plans and both EKS probes.
   Check the exact check names and GitHub Actions source. A skipped,
   absent or stale check is insufficient. Wait for normal release traffic.
2. Only after independent review and separate owner authorization, require
   `integration-passed` **alongside** `engines-passed`, lint, review-pr,
   run-trivy, signatures and all other existing controls. Confirm both are
   enforced on a fresh head before removing any duplicate work.
3. In a separate signed PR move `test-engines` to fixture-only execution.
   Keep its four completion markers. Make `engines-passed` require these,
   both EKS results and `integration-passed` before removing the original
   smoke steps. Validate the combined checks again. The orchestration stays
   in validate so the exception's two EKS runners stay in their approved
   job. Moving that job requires a separate socket-scope review. Future
   cloud coverage belongs to #82.
4. Before migration, revert the staging change if needed. After migration,
   restore the combined test-and-smoke jobs first in a reviewed PR while
   both checks still exist. Verify the restored gate, then obtain separate
   owner authorization before removing the extra requirement. Retire the
   staged workflow only after it is no longer required. If a check is
   broken, repair it in place and keep merges blocked until it passes.

## Isolated EKS on Floci

The `eks-isolated` job in `validate.yml` runs `atmos catalog eks-isolated`
on a fresh GitHub-hosted Linux runner for each engine. The required
`engines-passed` job runs even after a dependency fails or is skipped. It
requires success from both matrices and a distinct completion output from
each of the four combined jobs and each isolated probe. A failed, cancelled or skipped job or a missing probe
output cannot satisfy the gate. Checkov and zizmor stay advisory.

Keep using `atmos catalog smoke` for local work. The default EKS mock has
no Kubernetes API or Docker socket. Run `atmos catalog lint` to exercise
the probe markers and aggregate offline and to test isolation with stubbed
registry, Docker and firewall commands.

ADR 0001 assigns the isolated tests for `k8s/eks-auto-mode` to step 3d.3.
This is the first step that needs Floci to start a Kubernetes node. Its
[dedicated PR](https://github.com/thejrose1984/atmos-iac-catalog/pull/62)
adds the socket mount and its exception together, as D7 requires. D7 also
places emulator wiring in stack configuration, so the CI overlay limits
the mount to that test of the component. The new `eks-isolated` command
extends the [Atmos task list](../.atmos.d/commands.yaml) using D7's
existing command model. Neither change requires a new decision.

The [CI overlay](../stacks/ci/eks-isolated.yaml) imports the normal Floci
stack. Only the isolated command selects it via `ATMOS_STACKS_INCLUDED_PATHS`.
It enables k3s and binds the runner's Docker socket to Floci. Socket access
grants root-equivalent control of the runner, including its firewall.
The [exception](../compliance/exceptions.yaml) covers this job alone.
Use a disposable VM with read-only checkout, no persisted checkout token,
no shared cache and no cloud credentials. Never run the overlay on a
workstation or self-hosted runner.

1. Before starting Floci, the job checks the exception and pulls the pinned
   emulator and [k3s images](../stacks/ci/eks-images.txt) by digest. The
   overlay uses the requested EKS minor in Floci's k3s image template
   and selects the Auto Mode storage provisioner explicitly. The k3s
   manifest requests metrics-server v0.9.1. The isolated job updates that
   deployment to the preloaded v0.9.2 before waiting for its rollout.
   On a version bump, check the mapping, refresh all the system image
   tags and digests together and run the image scan. For each workload
   image, Docker Buildx reads the pinned index and its Linux amd64
   manifest. The job verifies both digests, fetches the config and layers
   from Docker Hub with anonymous read access and verifies every blob
   before building a single-platform OCI archive. This avoids incomplete
   exports from the runner's Docker image store.
2. The job installs the IPv4 filter in `DOCKER-USER` and rejects forwarded
   IPv6. It keeps both filters until GitHub discards the runner, including
   on failure. The ordinary smoke and the isolated job share the same state
   bootstrap, checked plan files, applies and second-plan checks.
3. The job finds the node by its pinned image, imports each archive into
   containerd and waits for the node, CoreDNS and metrics server. The
   node's bundled kubectl uses the local k3s context. A preloaded BusyBox
   pod tolerates the control plane's `NoSchedule` taint so it can run
   before any NodePool exists. It must reach Floci's readiness endpoint. Its request to `1.1.1.1:80`
   must fail and increment both the probe and reject counters on the runner.
4. Helmfile renders the first Auto Mode release from EKS state. OPA checks
   the disk key and the Kubernetes API checks the same file with a server-side
   dry run. This does not provision worker nodes or verify AWS scheduling,
   disk encryption, controller reconciliation or snapshots. See the
   [first deployment checks](../components/helmfile/k8s/eks-auto-mode/README.md#first-deployment-checks).

### Isolation stability evidence

For [#64](https://github.com/thejrose1984/atmos-iac-catalog/issues/64),
both Terraform and OpenTofu completed the isolated Atmos step and job
on attempt 1 in seven consecutive hosted validate runs after #62.
These are distinct heads. This evidence covers isolation only, not release
approval or the other checks on any PR.

| Source | Head | Validate run |
|---|---|---|
| main after #62 | `b16f969` | [52905804708](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52905804708) |
| #65 initial | `8378a4b` | [52907546348](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52907546348) |
| #65 final | `ba64b70` | [52908470665](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52908470665) |
| #66 | `3a31d66` | [52917267154](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52917267154) |
| main after #65 | `3f5ee10` | [52972006062](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52972006062) |
| #67 | `bb142b2` | [52973823376](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52973823376) |
| main after #67 | `08e1bfb` | [52982677482](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52982677482) |

### EKS image review on 2026-12-30

[Issue #56](https://github.com/thejrose1984/atmos-iac-catalog/issues/56)
tracks the image scan. On Linux amd64, Trivy 0.77.0 reported 35 fixable
HIGH package findings across 28 CVEs on the revised pins, with no CRITICAL
findings. The [exceptions](../compliance/exceptions.yaml) link each advisory
and expire on 2027-01-27. None of the 28 IDs appeared in the
[CISA KEV catalog](https://github.com/cisagov/kev-data/blob/develop/known_exploited_vulnerabilities.csv)
at review time.

- **CoreDNS** reported 19 findings. Eleven target the main module. Running
  `-version` on the exact image digest with networking disabled returned
  `CoreDNS-1.15.0`, Go 1.27.3 and revision `a6fde3f`. Trivy reads
  `v0.0.0-20261021021732-a6fde3fe339c` for the same revision. All eleven
  fixes shipped by 1.14.7. The remaining eight findings concern zstd,
  x/net and the Go runtime. CVE-2026-97044 occurs in both x/net and Go.
- **k3s** reported 16 findings. Ten concern SSH in x/crypto. Two x/net
  advisories occur in each of k3s, runc and the containerd shim, and
  both also apply to CoreDNS. The job uses no SSH sessions. Only the
  preloaded fixtures run in this disposable cluster. The dependency
  exceptions acknowledge residual risk until rebuilt images are available.
- **Metrics server and provisioner** had no matching findings. Trivy
  returned no scan targets for pause or BusyBox, so coverage is limited.

Recheck the tags against the current database before expiry and remove
each exception as soon as the corrected image or detection is available.
Do not carry exceptions to new tags.

## Floci image findings

### AWS Floci 2.8.0 verification on 2026-12-31

The [2.8.0 release](https://github.com/floci-io/floci/blob/2.8.0/CHANGELOG.md)
changes EKS endpoint resolution, access entries and Auto Mode storage.
Keep testing both the socket-free mock and the isolated server-side dry run.
The [AWS pin](../stacks/catalog/emulator/aws.yaml) uses the Docker Hub
index for Linux amd64 and arm64. Its amd64 manifest is
`sha256:71841dba637baf42ef2caaeff23d7466f3243e7bd292c7a11ffe493a5693458a`.

Trivy 0.77.0 (database updated 07:08 UTC) scanned the amd64 digest and
its saved image with `--scanners vuln --pkg-types os,library --ignorefile /dev/null`
at all severities, including unfixed findings. Both scans reported 15 LOW
and 17 MEDIUM package findings across 14 CVEs, zero HIGH or CRITICAL.
Trivy detected no language-specific files, so this gives no assurance
about embedded libraries. The image contains glibc `2.34-290.el9_9.3`.
CVE-2026-146838 no longer appeared. Only Azure and GCP remain in that
exception. No arm64 scan is claimed.

### Reviewing new findings

For a failed image scan, check the exact digest, affected package and fixed
version in the Trivy output. Prefer a patched stable release. If the latest
stable image still ships the vulnerable package, follow this review process
(ADR D6, D10).

1. Check the vendor advisory and CISA's
   [KEV catalog](https://www.cisa.gov/known-exploited-vulnerabilities-catalog).
   A CRITICAL finding or evidence of active exploitation requires explicit
   security approval recorded in the PR before accepting the risk. Escalate
   an existing exception immediately if either condition changes.
2. For each newly confirmed HIGH CVE, use a separate `kind: vulnerability`
   entry in [the catalog exceptions](../compliance/exceptions.yaml). List
   only affected image tags. Record the owner, `vulnerability-management`
   control, exposure, mitigations, tracking issue and removal condition.
   Set expiry within 30 days. Never renew automatically. Any extension
   needs a fresh scan and a reviewed PR.
3. The weekly `upstream-drift` job tracks stable releases. In the first
   patched release PR, bump the tag and digest, remove the old tag from
   the exception and delete the entry when no tags remain. Run
   `atmos catalog scan` and `atmos catalog policy`. A new tag gets no
   suppression from the old entry.

## Detail

**Enforced by policy, not convention.** A Rego rule in
`stacks/schemas/opa/ci/workflows.rego` checks every file in
`.github/workflows/` and fails the PR if a workflow:

- requests `id-token: write` or `permissions: write-all`;
- reads a secret or variable named like a cloud credential (`AWS_*`, `ARM_*`,
  `AZURE_*`, `GOOGLE_*`, `GCP_*`, `CLOUDSDK_*`);
- uses a cloud login action (`aws-actions/configure-aws-credentials`,
  `azure/login`, `google-github-actions/auth`);
- triggers on `pull_request_target`;
- merges PRs or turns on auto-merge (`gh pr merge`, auto-merge actions,
  `enablePullRequestAutoMerge`). No workflow merges anything (ADR D10);
- grants any write permission (`write` on any scope, or `write-all`),
  except, in `ai.yml`,
  `pull-requests: write` on the `review-pr` job, which posts the AI review's
  comments, and `contents: write` and `pull-requests: write` on the
  `resolve-comments` job, which resolves addressed review threads and checks out
  nothing (ADR D10). `contents: write` could merge through the API, so the
  ban on merging above applies to these jobs too. `issues: write` is allowed
  in `upstream-drift.yml` and `scan.yml`, which open tracking issues when a
  pin falls behind or a scan finds a fixable CVE (ADR D5, D10);
- mints a GitHub App token (`actions/create-github-app-token`) anywhere but
  `release-please.yml` (matched by path), whose App opens the Release PR
  and tags releases (ADR D10);
- sets a cloud endpoint variable (such as `AWS_ENDPOINT_URL` or
  `ARM_METADATA_HOSTNAME`) to anything other than a local emulator address;
- references an action by tag or branch instead of a full-length commit
  SHA (with the version as a comment, which Dependabot's `github-actions`
  updates keep current, ADR D10). A tag can be moved to other code, which is
  the same risk ADR D8 and ADR D16 close for releases and images. The repository
  also turns on GitHub's "require actions to be pinned to a full-length
  commit SHA" setting (`sha_pinning_required`; GitHub's documentation,
  checked 2026-12-15), and the rule gives forks the same check without it;
- has no top-level `permissions:` block, so no workflow falls back to the
  repository's default token permissions.

Literal dummy credentials that emulators expect (for example
`AWS_ACCESS_KEY_ID: test`, as the `floci` identity in `atmos.yaml` sets) are allowed. They are
plain values, not secret or variable reads, and they're useless against a real
cloud. The rule has its own `opa test` fixtures, and the exceptions file can't
waive it.

**Forks that deploy.** A fork that deploys to real clouds from its own
pipelines needs credentials, which this rule forbids. The rule therefore reads
an adopter-owned list of deploy workflows (`.github/live-deploy-workflows.yaml`,
empty in the catalog). Only the workflows listed there may log in to a cloud,
and only through OIDC (`id-token: write` with a cloud login action). Stored
cloud keys stay forbidden everywhere, and every other rule above still applies
to every workflow, the listed ones included.

**Emulator wiring is stack configuration, not component code.** Emulator stacks
(`stacks/deploy/<cloud>/floci.yaml`; `aws/floci.yaml`, stack `ci-use1-floci`,
today) point providers at the emulator. The stack's default identity is the
emulator one (`kind: aws/emulator` in `atmos.yaml`): Atmos sets the endpoint
and test credentials for each command and writes a
`providers_override.tf.json` with them, which both engines read. Components contain no emulator branches, and nothing is copied or
deleted by hand. `atmos catalog smoke` runs the emulator and the plans.

**CI state lives in the emulator.** Each emulator job first applies
`<cloud>/tfstate-backend` to the emulator with local state, exactly as the
bootstrap does (ADR D2), then runs every other component with the emulator's
object store as its backend: S3 on Floci, Blob Storage on floci-az, GCS on
floci-gcp. So `!terraform.output` wiring reads real state, and the
bootstrap is tested on every run. The state lasts only as long as the job.

Every backend the catalog supports, S3 native locking and azurerm with Entra ID
included, works with locking on its emulator under both engines
([evidence](adr/0001-evidence.md#state-backends-on-the-emulators-2026-12-15)), so
there's no local-state fallback. The emulator settings live only in the
emulator stacks' backend configuration (on AWS, `stacks/deploy/aws/floci.yaml`),
never in the stacks adopters deploy or in components:

- **S3:** `endpoints.s3` (and `endpoints.dynamodb` if used),
  `use_path_style`, and the `skip_*` credential and region checks.
- **azurerm:** the backend has no endpoint setting, so the job maps
  `<account>.blob.core.windows.net` and `login.microsoftonline.com` to
  floci-az (container `--add-host` or the runner's hosts file), sets
  `SSL_CERT_FILE` to floci-az's certificate, and sets `use_cli = false`.
  Entra ID auth is the default, so CI state needs no storage account key,
  the same as a real stack using workload identity; the access-key path
  stays tested for adopters who use it.
- **GCS:** `storage_custom_endpoint` pointing at floci-gcp's
  `/storage/v1/` path and a dummy `access_token`.

**What runs:**

- Every engine-dependent job runs in a matrix over `engine: [terraform,
  opentofu]`, selected through `ATMOS_COMPONENTS_TERRAFORM_COMMAND`. Both legs
  are required checks.
- **Every PR, per engine:**
  - `fmt -check`, `init -backend=false`, `validate` and `test`
    (mocked providers) for every component;
  - `tflint` with the AWS, Azure and Google rulesets;
  - `atmos validate stacks`, the stack policy (layer 1, `atmos catalog policy`), `opa test` on all Rego, and the
    shared-interface lint (ADR D3).
- **Every PR, once:** `gator verify` on the Gatekeeper constraint
  library (layer 3). Each template and constraint has suites of allowed
  and denied manifests, including the `velero` and threat-detection
  exemptions, so a broken template fails in seconds without a cluster,
  before the emulator job runs it.
- **Emulator job:** plan, the plan policy (layer 2), and apply where the
  emulator supports it. It runs per engine and per cloud. The k3s-backed
  clusters also run the Gatekeeper install, a known-bad manifest that must be
  denied (layer 3), and the backup-and-restore test (ADR D12).
  - **No destroy step.** GitHub discards the runner after each job, and
    the emulators and everything in them go with it. The emulator
    stacks therefore keep the production protections
    (`deletion_protection`, locked retention, key deletion windows), so
    CI tests the settings adopters deploy. Where an emulator enforces a
    protection, CI checks that a delete is refused (ADR D12, ADR D15). Local
    emulators are left running until the developer removes them.
  - **Which clouds run is derived, not hard-coded.** A setup step reads
    `atmos describe stacks` and starts a leg only for the clouds whose
    components the deploy stacks actually use. In the catalog, the examples
    cover all three, so all three run. In a fork that deploys only to Azure,
    only the floci-az leg runs, and AWS and GCP never block its PRs.
  - Emulator gaps are tracked as exceptions with an expiry, not skipped
    silently.
  - **Platform admission rules are reproduced in CI.** The emulators run
    plain k3s, so a workload that GKE Autopilot or AKS Automatic would
    refuse (a privileged container, a write-mode `hostPath`) would pass
    there. The emulator stacks therefore add Gatekeeper constraints that
    copy those platforms' documented restrictions, with the same
    exemptions the catalog configures in production (root for the
    `velero` data mover), so CI fails where the real platform would. The
    one emulator-only exemption is the node agent's `hostPath` for
    file-system backup, which CI uses because the emulators have no CSI
    snapshots (ADR D12). Pod Security `baseline` refuses any `hostPath`,
    so the emulator stacks label `velero` `privileged`, as an exceptions
    entry limited to them, and a stack rule keeps `baseline` everywhere
    else; Velero under the production label is a first-deployment check.
  - **The clusters have no internet access.** The job first pulls every image it
    pins (the emulators, k3s, the k3s system images for each pinned k3s release,
    and the test workloads), saves the workload images to tarballs, and adds a `DOCKER-USER`
    rule on the runner that rejects container traffic to anything outside the
    private address ranges. Then it starts the emulators and, as each cluster
    comes up, imports the tarballs into its node (`ctr -n k8s.io images import`);
    k3s retries the system pods by itself once their images are there. So a
    wiring mistake fails instead of reaching a real cloud, and an image the
    stacks forgot to pin fails to pull. The rule, not a Docker `--internal`
    network, is what cuts access: k3s exits on a network with no default route,
    and Floci and floci-gcp also attach their k3s containers to `bridge` and to
    networks they create themselves (Floci's VPC networks). The rule covers
    every network, and doesn't touch the runner's own traffic, so `terraform
    init` and the host's `docker pull` still work. That holds because CI runs
    the engine on the runner itself, not in a container (the azapi check ran
    it in one only on Docker Desktop); an engine in a container would need
    its `init` done before the rule goes in. The rule is a second layer
    behind the main control, CI holding no cloud credentials. The isolated
    EKS job tests the rule on GitHub-hosted runners with `sudo` and the
    runner's iptables. A pod must demonstrate that the filter rejected its
    public request on every run. Each emulator's
    pods reach it by IP; Floci's also by container name. The image list per
    k3s release is part of the pinned set, so a k3s bump that needs a new
    system image fails the job until the list is updated. Checked on all
    three emulators on 2026-12-15
    ([evidence](adr/0001-evidence.md#no-internet-access-for-emulator-clusters-2026-12-15)).
  - Each cloud's leg starts non-blocking, and
    becomes required once it is stable on both engines. Emulators are the only
    integration signal, so every leg is expected to become required.
- **CD is the release gate.** On the release-please Release PR, the full
  emulator end-to-end run (apply every example stack, Gatekeeper deny tests,
  backup and restore) must pass on both engines for every cloud the
  repo deploys to before the PR can merge and tag a version. For the catalog
  that is all three clouds, since it ships all three; a fork gates on its own
  set. "Deployed" in this repo's CD always means deployed
  to an emulator. release-please updates the Release PR with its GitHub
  App's token, so the gate runs on every update (ADR D10).
- **Atmos runs the emulators.** Each is an emulator component in
  `stacks/catalog/emulator/` (drivers `floci/aws`, `floci/az`,
  `floci/gcp`), started with `atmos emulator up <name> -s <stack>`, which
  waits until it is healthy, and stopped with `atmos emulator down`. Ports
  are bound to 127.0.0.1 only and every `up` starts from empty state.
  Only the [isolated EKS job](#isolated-eks-on-floci) mounts the Docker
  socket. Any further mount needs its own reviewed exception.
- **Emulator versions are pinned** by digest, with the release tag, like
  every image the catalog runs (ADR D16), and bumped in their own PRs.
  `upstream-drift` reports newer releases, since Dependabot can't see these
  pins.
- **The pull-through cache (ADR D9) is off in every CI stack.** One plan-only
  fixture turns it on with a placeholder secret reference.
