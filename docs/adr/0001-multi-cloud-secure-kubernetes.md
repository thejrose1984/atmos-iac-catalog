# ADR 0001: Multi-cloud secure Kubernetes on catalog-owned IaC, Atmos-driven, with OPA-enforced SOC 2

- **Status:** Proposed
- **Date:** 2026-12-14
- **Deciders:** @thejrose1984
- **Supersedes:** the README's "no committed Terraform" model for new
  components, and its note that the OpenTofu CI leg was dropped

## Context

The catalog today is an AWS-only, JIT-vendored Atmos catalog. It ships stack
configuration and `component.yaml` manifests pointing at upstream (mostly
Cloud Posse) components, never Terraform code. It covers remote state, the AWS
Organization tiers and a SOC 2-oriented VPC.

We want it to be an internal developer platform (IDP) that deploys a **secure
Kubernetes cluster on AWS (EKS), Azure (AKS) and GCP (GKE)**, with these
requirements:

1. **Atmos-driven and DRY.** Shared intent is declared once.
2. **Catalog-owned IaC.** The catalog ships its own Terraform/OpenTofu
   components rather than vendoring third-party ones (see the findings below).
3. **OPA enforces SOC 2 adherence** for a given cluster.
4. **Engine-neutral.** Everything works on **both Terraform and OpenTofu**, and
   CI tests that.
5. **Providers pinned at their latest stable release.**
6. **CI/CD runs only against cloud emulators** (the Floci family: Floci for
   AWS, floci-az, floci-gcp), never against live cloud accounts.
7. **Dependabot raises remediation PRs automatically**, and every one still
   needs a person's approval before it merges.

### Findings that shape this decision (checked 2026-12-14)

The first draft of this ADR kept the vendoring model. Investigating it turned up
the problems that led to requirement 2.

**Upstream components carry decisions we don't control:**

- **Architecture.** Cloud Posse components assume their reference
  architecture. The provider assumes a role looked up from `account-map`
  remote state, the VPC reads the flow-logs bucket through remote state, and
  naming goes through `null-label`. None of this exists on Azure or GCP, and
  it's why the sandbox on-ramp needs a provider-swap overlay.
- **Provider versions.** The latest `aws-eks-cluster` (v1.543.1) requires AWS
  provider `>= 6.42.0`. Meanwhile `account`, `organization`,
  `organizational-unit` and `vpc-flow-logs-bucket` still declare `< 6.0.0` at
  their latest releases. We found the caps are stale: with the constraint
  overridden to `~> 6.75`, all seven current components initialize on AWS
  6.75.0 under both engines. But each upgrade means overriding someone else's
  metadata.
- **Resource shape.** The Azure Verified Module for AKS (0.9.0, released
  2026-12-10) is pre-1.0 and uses only `azapi`. Its plan is a generic `body`
  object, which makes plan-time policy brittle.
- **Hidden gaps.** The CIS "default security group denies all" control isn't
  handled by the vendored VPC (`docs/soc2-vpc.md`, gap 1).
- **Our own vendoring bug.** `account-map` fails `validate` on every engine and
  provider version, because `included_paths: "**/*.tf"` drops the
  `account-info.tftmpl` template its outputs read. This bug is ours, not
  upstream's, but it shows that vendored code we never read or test fails
  quietly.

**OpenTofu behavior:** OpenTofu 1.12.3 (the toolchain pin) and 1.13.9 **ignore
`required_version` in `.tf` files** and enforce it only from `.tofu` files.
When `x.tf` and `x.tofu` both exist, OpenTofu loads only `x.tofu`, and
Terraform ignores `.tofu` files entirely. So `required_providers` can live
once in a `.tf` file that both engines read, while each engine's version pin
lives where only that engine enforces it (D4). We verified this with both
engines. Today's overlay pins nothing for OpenTofu.

**Testing works on both engines:** one `.tftest.hcl` file using
`mock_provider` passes unchanged under Terraform 1.14.9 and OpenTofu 1.12.3.

**Registries:** every provider we need is on both the Terraform and OpenTofu
registries. Latest stable on 2026-12-14: `hashicorp/aws` 6.75.0,
`hashicorp/azurerm` 5.16.0, `hashicorp/google` and `google-beta` 8.12.0.

**Emulators:** Floci (AWS), floci-az and floci-gcp back EKS, AKS and GKE with
real k3s clusters in Docker. CI can therefore plan and apply clusters, and run
in-cluster policy checks, without cloud credentials. Coverage still has gaps
per API.

**Prior art:** a pattern already proven in another Atmos project runs OPA at
the stack layer (Atmos `settings.validation`) and the plan layer (OPA on
`show -json`). It also keeps a control catalog that every Rego rule cites, and
exceptions that expire. This ADR adopts that pattern.

## Decision drivers

- No architectural decisions inherited from code we don't own.
- One statement of cluster security intent, not three hand-maintained copies.
- Evidence an auditor can follow from a SOC 2 criterion to the code and the
  rule enforcing it.
- No live cloud accounts, credentials or cloud cost anywhere in CI/CD.
- Consumers keep vendoring pinned tags of the catalog.
- Both engines work, proven on every PR.

## Decision

### D1. The repo is a vendorable catalog that ships its own code

The catalog still never applies to real clouds. Consumers vendor **this repo's
components** by tag (`atmos vendor pull` from
`github.com/thejrose1984/atmos-iac-catalog//components/terraform/<cloud>/<name>?ref=vX.Y.Z`)
and apply from their own repos. Deploy stacks here are **validated examples**.
"Deploy a secure cluster" means a consumer imports one
`stacks/catalog/k8s/<cloud>` entry plus a compliance mixin and gets a compliant
cluster.

### D2. Catalog-owned components, built on provider resources

Each component is a root module written in this repo directly against provider
resources:

| Cloud | State | Network | Cluster |
|---|---|---|---|
| AWS | `aws/tfstate-backend` (S3) | `aws/network`: VPC, private subnets, NAT, flow logs to an encrypted bucket, default SG locked to deny-all | `aws/eks`: cluster, managed node groups, KMS secrets encryption, control-plane logs, access entries |
| Azure | `azure/tfstate-backend` (Storage) | `azure/network`: VNet, subnets, NAT gateway, NSG flow logs | `azure/aks` (`azurerm`, typed): private API, Entra RBAC, local accounts off, Key Vault KMS, diagnostic logs |
| GCP | `gcp/tfstate-backend` (GCS) | `gcp/network`: VPC, subnets, Cloud NAT, flow logs | `gcp/gke`: private cluster, Workload Identity, Shielded Nodes, Cloud KMS database encryption, logging |

Rules:

- **No third-party modules by default.** A third-party module (Cloud Posse,
  `terraform-aws-modules`, AVM, `terraform-google-modules`, …) is allowed only
  through its own ADR stating why provider resources aren't enough. It is then
  pinned exactly.
- **Every component is self-contained,** so a consumer can vendor it alone:
  no `../` module paths, no remote-state lookups, no role assumption inside the
  provider block. Credentials come from the environment (Atmos auth or the
  consumer's CI). Inputs from other components are wired in stack config with
  Atmos `!terraform.output`.
- **Secure by default.** The insecure option is never the default, and HCL
  `validation` blocks reject unsafe combinations, such as a public API with no
  allowed CIDRs. These guardrails hold even for consumers who don't run the
  OPA policies.
- **Naming and tags come from Atmos.** Components take `name` and `tags`
  inputs. There's no `null-label`, and no naming logic in HCL.
- **Existing vendored components** (`organization`, `organizational-unit`,
  `account`, `account-map`, and the current `vpc` / `vpc-flow-logs-bucket` /
  `tfstate-backend`) become **legacy**. They keep working under the current
  overlay mechanism, with AWS raised to the latest stable major (D5). New
  components never depend on them. ADR 0002 decides whether the Organization
  tier is rewritten or retired.
- **Gatekeeper is not Terraform.** It's installed by an Atmos helmfile
  component from the upstream Helm chart (D6).

Identity and account structure on Azure (subscriptions) and GCP (projects) is
**out of scope**. Components take subscription and project IDs as inputs.

### D3. DRY model: one interface for all three clusters

Because we own the code, the three cluster components share **one input
interface** for everything that means the same thing on each cloud. The shared
intent then goes straight into `vars`, with no translation layer:

```yaml
# stacks/catalog/k8s/baseline.yaml: shared by EKS, AKS and GKE
components:
  terraform:
    k8s-cluster/defaults:
      metadata:
        type: abstract
      vars:
        kubernetes_version: "<minor>"
        api_public: false
        api_allowed_cidrs: []
        secrets_encryption: true
        audit_logs: true
        local_accounts: false
        pull_through_cache:
          enabled: false       # D9
```

```yaml
# stacks/catalog/k8s/eks.yaml: only what is AWS-specific
import:
  - catalog/k8s/baseline
components:
  terraform:
    k8s-cluster:
      metadata:
        component: aws/eks
        inherits: [k8s-cluster/defaults]
      vars:
        subnet_ids: !terraform.output network private_subnet_ids
```

`aks.yaml` and `gke.yaml` look the same, apart from their own cloud-specific
inputs. A CI lint checks that every cluster component declares the shared
inputs with the same names, types and defaults.

Target layout:

```
components/terraform/{aws,azure,gcp}/<component>/   # catalog-owned HCL
  versions.tf  opentofu.tofu                        # providers + engine pins (D4)
  tests/*.tftest.hcl                                # mocked-provider tests (D7)
components/terraform/<legacy>/component.yaml        # vendored, legacy (D2)
components/helmfile/k8s/gatekeeper/                 # D6
stacks/catalog/{aws,azure,gcp}/<component>.yaml
stacks/catalog/k8s/{baseline,eks,aks,gke,gatekeeper}.yaml
stacks/mixins/compliance/soc2.yaml                  # sets settings.compliance
stacks/schemas/opa/{stack,plan,ci}/                 # Rego + tests
stacks/deploy/{aws,azure,gcp}/...
compliance/{controls,exceptions}.yaml
```

The empty root `mixins/` moves to `stacks/mixins/`, because stack imports
resolve under `stacks/`.

### D4. Engine-neutral HCL

- **Providers are declared once; engine pins live in separate files.** Each
  component has:
  - `versions.tf`: the only `required_providers` block, read by both engines,
    plus Terraform's `required_version`, which OpenTofu ignores in `.tf`
    files;
  - `opentofu.tofu`: only OpenTofu's `required_version`. It has a different
    base name on purpose, so it doesn't shadow `versions.tf`.

  We verified that both engines install the providers from `versions.tf`, that
  OpenTofu 1.13.9 is rejected by `opentofu.tofu`'s `~> 1.12.0`, and that
  Terraform is rejected by a wrong pin in `versions.tf`. A same-named
  `versions.tofu` was rejected as a design: it would duplicate the provider
  block, and Dependabot (D10) would then bump only one copy.
  `check-versions.sh` asserts both pins match `.tool-versions`.
- **Allowed language features are the intersection of both engines.** No
  Terraform `action` blocks or `.tfquery.hcl` list queries, and no OpenTofu
  state encryption, provider `for_each` or other `.tofu`-only syntax beyond
  the version pair. Consumers may still enable engine-specific features, such
  as OpenTofu state encryption, in their own configuration.
- **Tests use `.tftest.hcl`**, which both engines run.
- **Lock files are not committed.** The two registries produce different
  hashes, and consumers resolve their own.

### D5. Providers pinned at the latest stable release

- Each provider gets one catalog-wide constraint with its floor at the latest
  stable minor and its ceiling at the next major: `aws ~> 6.75`,
  `azurerm ~> 5.16`, `google`/`google-beta ~> 8.12`. Pre-releases are never
  used.
- In catalog-owned components, the constraint is written directly in
  `versions.tf`. Legacy vendored components keep the override-file mechanism:
  `catalog-versions_override.tf` carries the provider constraint, with stale
  upstream caps overridden, and an `opentofu_override.tofu` adds OpenTofu's
  pin. They must still initialize and validate on both engines.
- Dependabot (D10) raises floors in catalog-owned components. The existing
  `upstream-drift` workflow covers what Dependabot can't see: the engine pins
  in `.tool-versions`, and the legacy override files.
  - Floors are raised routinely.
  - A new major is adopted in its own PR once the D7 checks pass on it.
  - Trailing behind is allowed only through a `compliance/exceptions.yaml`
    entry with an owner and an expiry.

### D6. OPA enforces SOC 2 at three layers

SOC 2 is a set of criteria, not a technical benchmark. Each rule therefore cites
the **SOC 2 criterion** (CC6.x, CC7.x, and so on) and, where one exists, the
**CIS benchmark item** for EKS, AKS or GKE it implements. Citations are written
in `# METADATA` `custom.controls`. Every ID cited must exist in
`compliance/controls.yaml`, and a generated matrix in `docs/compliance.md`
shows coverage per cloud. The mapping is the catalog's own reading of the
criteria. An auditor confirms it for a real assessment.

| Layer | Tool | Checks | Runs |
|---|---|---|---|
| 1. Stack | Atmos `settings.validation` (`schema_type: opa`) | the shared cluster inputs, for stacks whose `settings.compliance` lists `soc2` | `atmos validate stacks` (existing CI job), and automatically before every plan/apply |
| 2. Plan | `opa eval` on `<engine> show -json` | the resources the engine will actually create: endpoint access, encryption, logging, node security | emulator plan job, once per engine |
| 3. Runtime | OPA Gatekeeper + `gatekeeper-library` constraint templates, plus Pod Security Admission `restricted` | admission control and audit inside the cluster | in-cluster; CI on the emulators' k3s clusters |

Choices inside D6:

- **Gatekeeper is installed by an Atmos helmfile component,** the same way on
  all three clouds. We don't use the AKS Azure Policy add-on or GKE Policy
  Controller: each brings its own Gatekeeper, which would split the policy
  library per cloud. Enforcement is `deny` on stacks with a compliance
  profile and `warn` elsewhere.
- **Plan rules match typed resources** (`aws_eks_cluster`,
  `azurerm_kubernetes_cluster`, `google_container_cluster`). Owning the code
  means the resource shapes are known and stable.
- **Image-source rules don't assume a cache.** The Gatekeeper allowed-registries
  constraint takes its list from stack config. That list holds the upstream
  registries, plus the cache endpoint only when D9 is turned on.
- **Accepted gaps go in `compliance/exceptions.yaml`**, with an owner, the
  controls affected and an expiry date of at most one year. A CI rule fails on
  expired or malformed entries.

### D7. CI/CD runs on Floci emulators only, on both engines

**No live cloud accounts.** Every pipeline that plans, applies, deploys or
releases targets Floci, floci-az or floci-gcp running in the CI job's own
Docker. No workflow holds cloud credentials, cloud-side OIDC trust is not set
up, and no account IDs, subscription IDs or project IDs are stored in the
repo's secrets or variables. Live-cloud deployment happens only in consumers'
own repos and pipelines (D1).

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
  `enablePullRequestAutoMerge`). No workflow merges anything (D10);
- grants `contents: write` or `pull-requests: write`, except
  `release-please.yml`, which needs them to open the Release PR and tag
  releases (matched by path). It still can't merge;
- sets a cloud endpoint variable (such as `AWS_ENDPOINT_URL` or
  `ARM_METADATA_HOSTNAME`) to anything other than a local emulator address.

Literal dummy credentials that emulators expect (for example
`AWS_ACCESS_KEY_ID: test`, as `floci-smoke` sets today) are allowed. They are
plain values, not secret or variable reads, and they're useless against a real
cloud. The rule has its own `opa test` fixtures, and the exceptions file can't
waive it.

**Emulator wiring is stack configuration, not component code.** Emulator
stacks (`stacks/deploy/<cloud>/floci.yaml`) point providers at the emulator.
They use Atmos's `providers:` section, rendered as a `providers_override.tf.json`
that both engines read, plus the providers' endpoint environment variables.
Components contain no emulator branches. This replaces today's `floci-plan`
hack that deletes the vendored `provider.tf`.

**What runs:**

- Every engine-dependent job runs in a matrix over `engine: [terraform, opentofu]`,
  selected through `ATMOS_COMPONENTS_TERRAFORM_COMMAND`. Both legs are required
  checks.
- **Every PR, per engine:**
  - `fmt -check`, `init -backend=false`, `validate` and `test`
    (mocked providers) for every catalog-owned component;
  - the same `init` + `validate` for each legacy vendored component;
  - `tflint` with the AWS, Azure and Google rulesets;
  - `atmos validate stacks` (layer 1), `opa test` on all Rego, and the
    shared-interface lint (D3).
- **Emulator job:** plan, the plan policy (layer 2), apply where the emulator
  supports it, then destroy. It runs per engine, per cloud, against Floci,
  floci-az and floci-gcp. The k3s-backed clusters also run the Gatekeeper
  install and a known-bad manifest that must be denied (layer 3).
  - Emulator gaps are tracked as exceptions with an expiry, not skipped
    silently.
  - Each cloud's leg starts non-blocking, like today's `floci-smoke`, and
    becomes required once it is stable on both engines. Emulators are the only
    integration signal, so every leg is expected to become required.
- **CD is the release gate.** On the release-please Release PR, the full
  emulator end-to-end run (apply every example stack, Gatekeeper deny tests,
  destroy) must pass on both engines for all three clouds before the PR can
  merge and tag a version. "Deployed" in this repo's CD always means deployed
  to an emulator.
- **Emulator versions are pinned** (image tag or digest) like any other
  dependency, and bumped in their own PRs.
- **The pull-through cache (D9) is off in every CI stack.** One plan-only
  fixture turns it on with a placeholder secret reference.

### D8. Release and migration

This is breaking for consumers (new component paths, the end of "no committed
Terraform", and the versioning model), so it ships as `feat!` changes. The
catalog is pre-1.0 with `bump-minor-pre-major`, so release-please bumps the
minor version.

New deployments use the catalog-owned components. Existing deployments of the
vendored `vpc` / `vpc-flow-logs-bucket` / `tfstate-backend` keep working, since
those components stay as legacy (D2). Moving a live VPC onto `aws/network` is a
state migration with `import` blocks, not an in-place upgrade. The migration
guide documents it, and nothing forces it.

### D9. Registry pull-through caches are opt-in

Pull-through caches are ECR pull-through cache rules, ACR cache rules and
Artifact Registry remote repositories. They are **off by default** and never a
prerequisite for a working or compliant cluster.

- **Why:** for upstreams that require authentication, such as Docker Hub,
  GHCR or GitLab, each cloud needs a credential: a Secrets Manager secret
  (`ecr-pullthroughcache/` prefix), a Key Vault credential set, or a Secret
  Manager secret. The third-party registry issues that credential to a person
  or an organization, so Atmos and Terraform can't create it. Passing its value
  through IaC would also write it into state. Some upstreams need no
  credential (for example ECR Public), but the feature stays opt-in as a whole
  so there is one switch to reason about.
- **How:** `pull_through_cache.enabled` defaults to `false`. A consumer turns
  it on per stack and lists the upstreams. Each upstream that needs
  authentication names an **existing** secret by name or ARN. The components
  never create the secret and never hold its value. Consumers create it out
  of band, before the plan.
- **Guardrails:**
  - An HCL `validation` block, and a stack-layer rule (D6, layer 1), fail when
    the cache is enabled for an upstream that needs authentication but no
    secret reference is set.
  - The stack rule also fails if a credential value, rather than a reference,
    appears in stack configuration.
  - When the cache is enabled, its endpoint is added to the allowed-registries
    list (D6).
- **Not a SOC 2 control here.** The cache helps with availability and supply
  chain, but the catalog doesn't claim it for any criterion. Image provenance
  is enforced through the allowed-registries constraint whether or not a cache
  is used.

### D10. Dependabot raises remediation PRs; people approve them

**What Dependabot can and can't see.** The GitHub Advisory Database covers
Composer, Erlang, Go, GitHub Actions, Maven, npm, NuGet, pip, Pub, RubyGems,
Rust and Swift. It does **not** cover Terraform, OpenTofu, Docker or Helm.
Dependabot *alerts* and *security updates* therefore fire for our GitHub
Actions and any tooling packages, but never for providers, container images or
charts. For those, Dependabot *version updates* are what deliver CVE fixes, and
a scanner (below) is what detects that a fix is needed.

**Ecosystems configured** (`.github/dependabot.yml`):

| Ecosystem | Covers | CVE-driven security updates |
|---|---|---|
| `github-actions` | workflow actions (already configured) | yes |
| `terraform` | `required_providers` in every catalog-owned component's `versions.tf` | no: version updates |
| `docker-compose` | emulator images, pinned in `ci/emulators.compose.yaml` instead of inline `docker run` tags | no: version updates |
| `helm` | Gatekeeper, as a local wrapper `Chart.yaml` that depends on the upstream chart and that the helmfile component deploys. Dependabot also bumps the images the chart references | no: version updates |
| any tooling ecosystem we add (for example `gomod` for test helpers, `pip` for scripts) | | yes |

Rules:
- The `opentofu` ecosystem is not configured. Providers are declared only in
  `versions.tf` (D4), which the `terraform` ecosystem already covers.
- The `terraform` ecosystem is enabled only for catalog-owned components, not
  `overlays/`. The `CLAUDE.md` note that it is deliberately disabled is
  replaced.
- The engine pins (`.tool-versions`) and the legacy overrides stay with
  `upstream-drift` (D5).

**Schedule.** Version updates run daily for `terraform`, `docker-compose` and
`helm`. A provider, image or chart fix then lands within a day of its release,
even though no advisory will trigger it. Updates are grouped per ecosystem to
keep the PR count manageable. Security updates are never delayed by grouping or
cooldown.

**Detection.** Because the advisory database is blind to these ecosystems, a
Trivy job scans on every PR and daily on `main`:
- the emulator and Gatekeeper images, for CVEs;
- the catalog-owned HCL, for misconfiguration.

A CVE rated HIGH or CRITICAL with a fixed version available fails the job.
On `main` it opens an issue, so a fix that needs more than a version bump
isn't silently missed. Accepted findings go in `compliance/exceptions.yaml`
with an owner and an expiry, the same as other gaps.

**Human approval, no auto-merge.** Dependabot opens PRs automatically, and
nothing merges automatically:
- Branch protection on `main` requires the D7 checks and **one approving
  review** for every PR, Dependabot's included. Repository auto-merge stays
  disabled, and no workflow merges PRs (the D7 workflow rule enforces this).
- The reviewer checks that the D7 checks passed, reads the changelog of the
  bumped dependency, and gives a major version extra scrutiny, since a new
  major is adopted only in its own PR (D5).
- Security updates are labelled `security` and reviewed first.
- Dependabot is the PR author, so a sole maintainer can approve its PRs.
  GitHub only blocks approving your own PRs.

**Reaching consumers.** Consumers pin tags, so a fix on `main` doesn't
protect anyone until it is released. Dependabot commits use the
`fix(deps):` prefix, so release-please opens a patch Release PR, and that
Release PR still needs the emulator end-to-end gate (D7) and a maintainer's
approval, like any other PR.

## Consequences

**Positive**

- No inherited architecture. No `account-map`, role assumption or remote-state
  coupling, so the sandbox on-ramp needs no provider-swap overlay.
- One input interface for all three clusters. DRY needs no templating layer,
  and policies check one set of names.
- Security controls live in code we read, test and map. Gaps like the default
  security group get closed in our own components.
- Plan policies match typed, stable resource shapes.
- Both engines are proven on every PR. OpenTofu gets a real version pin for the
  first time.
- Provider upgrades happen on our schedule, without overriding upstream
  metadata.

**Negative / risks**

- **We own every line, and every bug.** Upstream modules carry years of fixes
  for edge cases; ours start from zero. The tests, the plan policy and the
  emulator apply mitigate this, but they don't remove it.
- **More code to build before the first cluster ships,** especially three
  networks and three clusters.
- **Provider and cloud changes are now our work.** New EKS, AKS or GKE
  features, deprecations and provider majors all need us to act.
- **Two models coexist** (owned and legacy vendored) until ADR 0002 resolves
  the Organization tier.
- One Gatekeeper library on every cloud forgoes the managed add-ons' native
  portal reporting.
- The CI matrix roughly doubles CI time, and emulator apply adds more.
- **Emulator fidelity is the ceiling on what CI/CD proves.** A release is
  tested end to end only against emulators. Real-cloud behavior, such as IAM
  evaluation, quotas, managed add-on versions, and API features the emulators
  don't implement, is proven only when consumers deploy. Emulator gaps
  surface as exceptions, and may need fixes upstream in the Floci projects
  before a control can be tested.
- **CVE detection is partial for IaC dependencies.** No advisory
  feed exists for providers, images or charts, so remediation depends on
  daily version updates plus Trivy detection, not on CVE-triggered PRs. Fixes
  that need code changes, not version bumps, still need a person.
- **Remediation is only as fast as review.** Daily Dependabot PRs plus their
  Release PRs need a maintainer's attention, and a security fix waits on a
  person. Grouping updates per ecosystem and the `security` label keep the
  queue manageable, but it's an ongoing cost.
- Without the opt-in cache, clusters pull straight from upstream registries.
  They are exposed to upstream rate limits and outages, and private clusters
  need egress to those registries.

## Alternatives considered

- **Keep vendoring upstream components** (this ADR's first draft). Rejected:
  it inherits the upstream architecture (`account-map`, remote state,
  `null-label`), upstream version caps and opaque resource shapes (azapi). It
  also leaves us testing code we don't own.
- **Own root modules that wrap community child modules**
  (`terraform-aws-modules/eks`, AVM, `terraform-google-modules`). Rejected as
  the default: the child modules still carry their own decisions, version caps
  and bugs. It stays available per module through an ADR (D2).
- **Fork the upstream components.** Rejected: it combines owning the code with
  carrying someone else's architecture and merge burden.
- **Pin to AWS provider v5 to avoid the upgrade.** Rejected: v5 is old
  (requirement 5).
- **Kyverno instead of OPA Gatekeeper.** Rejected: OPA is a requirement, and
  Rego can then be shared across all three layers.
- **Managed policy add-ons (AKS Azure Policy, GKE Policy Controller).**
  Rejected because they split the policy library. EKS has no equivalent.
- **Terraform only.** Rejected by requirement 4.
- **Live-account CI/CD, alone or alongside emulators** (OIDC into sandbox
  accounts). Rejected by requirement 6: it brings credentials, trust policies
  and cloud cost into the repo, and a public catalog can't safely hold them.

## Implementation plan (one PR each)

1. **Foundations** (`refactor!`):
   - the new layout;
   - the `versions.tf` + `opentofu.tofu` convention and its lint;
   - Dependabot configuration, branch protection (required checks plus one
     approval) and the scanners (D10);
   - the engine matrix in `validate` (fmt, validate, test, tflint);
   - the `ci/workflows.rego` no-live-accounts rule, with its tests;
   - legacy components raised to AWS `~> 6.75` through their override files;
   - the provider-currency check in `upstream-drift`;
   - the `account-map` `included_paths` fix.
2. **Policy scaffolding:** `schemas.opa` in `atmos.yaml`, the control catalog,
   the exceptions file, stack-layer Rego with `opa test`, the shared-interface
   lint, and the matrix generator.
3. **AWS:** `aws/tfstate-backend`, `aws/network` and `aws/eks`, with tests,
   plan rules and a Floci plan/apply on both engines.
4. **GCP:** `gcp/tfstate-backend`, `gcp/network` and `gcp/gke` on floci-gcp.
5. **Azure:** `azure/tfstate-backend`, `azure/network` and `azure/aks` on
   floci-az.
6. **Gatekeeper:** the helmfile component, the constraint library, and
   in-cluster deny tests on all three emulators.
7. **Opt-in pull-through cache** (D9) on all three clouds, with its validation,
   stack rules and the plan-only CI fixture.
8. **Release gate:** the end-to-end emulator run on Release PRs, all three
   clouds, both engines.
9. **Docs:** `docs/compliance.md` matrix, the README and `CLAUDE.md` rewrite
   for the new model, and the migration guide.

## Open questions

- **Cluster tenancy:** one shared cluster per environment, or one per
  workload? This affects node-pool defaults and the Gatekeeper namespace
  policies.
- **Customer-managed keys:** must secrets encryption use customer-managed
  keys on all three clouds (AWS KMS, Key Vault, Cloud KMS), or are
  provider-managed keys acceptable?
- **Engine pins:** should the engines follow the same latest-stable rule as the
  providers? The pins are Terraform 1.14.9 and OpenTofu 1.12.3, while
  Terraform 1.15 and OpenTofu 1.13 are GA.
- **State locking:** use S3 native locking (`use_lockfile`) instead of
  DynamoDB for `aws/tfstate-backend`? This needs checking on both engines
  before PR 3.
- **Organization tier (ADR 0002):** rewrite `organization`,
  `organizational-unit`, `account` and `account-map` as owned components, or
  retire them and leave account structure to consumers?
- **Foundation tiers on Azure and GCP:** a follow-up ADR, or a consumer
  concern?
