# AGENTS.md

Guidance for coding agents and AI reviewers working in this repository
(Codex, Claude Code, CodeRabbit and others). `CLAUDE.md` imports this file;
edit this one.

## What this repo is (read this first)

An [Atmos](https://atmos.tools) catalog for secure, serverless Kubernetes
(EKS Auto Mode, AKS Automatic, GKE Autopilot) on AWS, Azure and GCP.
[ADR 0001](docs/adr/0001-multi-cloud-secure-kubernetes.md) records every
decision (D1-D17) and the implementation plan; read the decision a change
touches before making it, and don't contradict it without amending the ADR.

The repo is mid-migration (ADR 0001, D2):

- **Catalog-owned components** (`components/terraform/{aws,azure,gcp}/<name>/`,
  and helmfile components in `components/helmfile/k8s/<name>/`) are committed
  code, written in this repo against provider resources. This is
  the target model; the plan builds them one step at a time (`aws/tfstate-backend`,
  `aws/network` and `aws/eks` exist, `k8s/eks-auto-mode` and the Azure and GCP
  ones follow).
- **Legacy components** (`components/terraform/<name>/`: `tfstate-backend`,
  `vpc`, `vpc-flow-logs-bucket`, `organization`, `organizational-unit`,
  `account`, `account-map`) are Cloud Posse modules vendored just-in-time into
  git-ignored files. Only `component.yaml` and `README.md` are committed; never
  commit their `.tf`. Run `atmos catalog vendor [name]` to materialize them.
  They're frozen (see "Making changes") until replaced or retired.

The catalog never applies to a real cloud: CI runs only on the Floci
emulators and mocked tests (D7). Adopters fork or vendor it (D1); in a fork,
the catalog never writes to adopter-owned paths (`stacks/deploy/<adopter>/`,
`compliance/exceptions.d/`, `compliance/cis.d/`,
`.github/live-deploy-workflows.yaml`).

## Catalog-owned components

Rules every new component follows (ADR 0001, D2-D7, D14, D17):

- **Provider resources only.** No third-party modules; the plan rules read
  the root module only.
- **Both engines.** `versions.tf` holds the only `required_providers` block
  and Terraform's pin; `opentofu.tofu` holds OpenTofu's pin (see "Version
  governance").
- **Mocked tests** in `tests/*.tftest.hcl` (`mock_provider`, no cloud), run by
  `atmos catalog test` on both engines. Test each input validation in its own
  `run` (one `expect_failures` value per run), and pin computed attributes a
  check reads with `mock_resource` defaults.
- **A catalog entry** `stacks/catalog/<cloud>/<name>.yaml` with the defaults,
  imported by the Floci stack and `stacks/deploy/test.yaml`.
- **Shared inputs** (D3, such as `kms_rotation_days`) are written into the
  component by `./scripts/check-interface.sh --write` from
  `components/terraform/test/cluster-interface/variables.shared.tf`; the lint
  fails on drift (see "Policy").
- **Plan rules** for its security settings in
  `stacks/schemas/opa/plan/<cloud>.rego`; settings whose values are unknown at
  plan time are checked by the mocked tests instead.
- **No public interfaces** (D14): no public endpoints, IPs or buckets.
- **No secret values in Terraform state** (D17): a value Terraform must set
  goes through a write-only attribute (such as `secret_string_wo`). An
  exception must be heavily documented and justified in
  `compliance/exceptions.yaml`.
- **Emulator settings** (endpoints, skip flags, test credentials) live only in
  the emulator stacks' provider and backend config, never in a component (D7).
- **The Floci smoke** applies it and requires a second plan with no changes;
  an attribute the emulator doesn't keep is an `emulator-gap` exception that
  links the upstream issue.

## Common commands

Everything is Atmos: the IaC, the emulators and every tool. There is no
Makefile. The tasks are custom commands in `.atmos.d/commands.yaml`, and CI
runs the same commands.

```bash
atmos catalog vendor [name]   # JIT-vendor legacy components, verify against vendor.lock.yaml
atmos catalog validate        # stacks, workflows (actionlint), committed HCL fmt on both engines (offline)
atmos catalog lint            # version-policy + cluster-interface lints, and every `policy` check (offline)
atmos catalog policy          # OPA tests, workflow rule, stack policy, address plan, exceptions, controls, CIS, matrix
atmos catalog matrix          # regenerate docs/compliance.md after changing a rule or control
atmos catalog test            # mocked tests + fixtures: terraform test + lint, plan policy (no cloud)
atmos catalog smoke           # Floci up, bootstrap aws/tfstate-backend, apply aws/network and aws/eks, plan legacy components, Floci down
atmos catalog govcheck        # EXECUTE the legacy override merge on both engines (network)
atmos catalog scan            # Trivy: pinned images and catalog-owned HCL (network)
atmos catalog drift           # is any pin behind latest? (network)

ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos <cmd>   # run on OpenTofu instead of terraform
```

Run `atmos catalog validate && atmos catalog lint` before pushing.

**Tools.** Every CLI is pinned in `.tool-versions` (`terraform 1.17.3`,
`opentofu 1.13.12`, tflint, opa, trivy, jq, …), with an alias to its Aqua
package under `toolchain.aliases` in `atmos.yaml` (tflint, trivy and velero
keep the tag's `v`). Atmos installs them into `.tools/` (git-ignored): each
`atmos catalog` command declares the CLIs it calls in `dependencies.tools`,
and each deploy stack declares the engines there (without that, `atmos
terraform plan` falls back to a bare `$PATH` lookup). Those versions must
equal `.tool-versions`; `check-versions.sh` asserts it. Atmos's toolchain
names OpenTofu `opentofu` (`atmos toolchain exec opentofu -- …`), not `tofu`.

**Atmos version.** `atmos.yaml` pins `version.use` (1.235.1) and a floor,
`version.constraint.require` (>= 1.235.0). An installed atmos older than the
floor stops ("requires Atmos >= 1.235.0") instead of switching to `use`, so
upgrade it. CI installs Atmos from `ghcr.io/cloudposse/atmos` pinned by digest
through `.github/actions/setup-atmos` (on the runner host, so emulators bind
its 127.0.0.1); `validate.yml`'s `test-engines` runs both engines on `use` and
the floor.

**Job summaries.** Every `atmos catalog` command writes its results to the
GitHub job summary: native commands (`terraform plan/test/lint`) their own,
the rest a results table through `scripts/atmos/report.star` (Atmos's `ci`
module; `ci:` in `atmos.yaml`). New checks go through `run_checks` there.

**Floci.** Floci is an Atmos emulator component
(`stacks/catalog/emulator/{aws,azure,gcp}.yaml`: driver `floci/aws|az|gcp`,
image pinned by digest, port bound to 127.0.0.1), imported by the Floci stack
`stacks/deploy/aws/floci.yaml` (`ci-use1-floci`). That stack's default
identity is `floci` (`kind: aws/emulator` in `atmos.yaml`), which gives every
command Floci's endpoint and test credentials; the global default identity is
`ambient` (leaves the environment alone), so no other stack touches an
emulator. `atmos emulator up|down aws -s ci-use1-floci` starts and stops it;
`atmos catalog smoke` does both around the plans. See `docs/floci-local.md`.

`scan.yml` runs Trivy; accepted findings go only in `compliance/exceptions.yaml`.

## Version governance (the central non-obvious mechanism)

ADR 0001 D4/D5 (`docs/versions.md`): engines and providers are pinned at
their latest stable release, and **both Terraform and OpenTofu are tested**.
Terraform `1.17.3` / components `~> 1.17.0`; OpenTofu `1.13.12` / `~> 1.13.0`;
AWS `~> 6.75`, azurerm `~> 5.16`, google `~> 8.12`.

- **OpenTofu reads `required_version` only from `.tofu` files**, and Terraform
  ignores `.tofu` files. Catalog-owned components
  (`components/terraform/{aws,azure,gcp}/*`, committed HCL) keep the only
  `required_providers` block plus Terraform's pin in `versions.tf`, and only
  OpenTofu's pin in `opentofu.tofu`.
- **Legacy vendored components** keep override files, but nobody copies them:
  each legacy component's catalog entry inherits the abstract component
  `legacy-versions` (`stacks/catalog/versions/legacy.yaml`), whose `generate:`
  section Atmos writes on every terraform command
  (`components.terraform.auto_generate_files: true`):
  `catalog-versions_override.tf` (merges per provider, replacing upstream's aws
  constraint and stale `< 6.0.0` caps; a plain second file would fail `init`)
  and `opentofu_override.tofu`. `generate:`, not Atmos's
  `required_version`/`required_providers` keys: those aren't inherited (Atmos
  1.235.1).
- **`scripts/check-versions.sh`** (offline, `atmos catalog lint`) checks
  everything against `.tool-versions`; `scripts/test-check-versions.sh` tests
  the lint. **`scripts/check-override-merge.sh`** (`atmos catalog govcheck`)
  runs the merge on both engines.

To move a pin, change `.tool-versions`, the deploy stacks' and commands'
`dependencies.tools`, `stacks/catalog/versions/legacy.yaml` and every
catalog-owned `versions.tf`/`opentofu.tofu` together; the lint fails until
they agree.

## Files Atmos writes into vendored components

Nothing is copied into a vendored component by hand. Abstract components hold
`generate:` sections and components inherit them (`metadata.inherits`):

- `legacy-versions` (`stacks/catalog/versions/legacy.yaml`): the version
  policy, inherited by every legacy component's catalog entry.
- `single-account-provider` (`stacks/catalog/providers/single-account.yaml`):
  replaces upstream's assume-role `providers.tf` with a plain provider (and
  declares `account_map_enabled`/`account_map`, which upstream declares
  there). Inherited in the sandbox and Floci stacks only.

`atmos describe component <c> -s <stack>` shows them under `generate`. Atmos
overwrites but never deletes, so after a single-account stack, run
`atmos catalog vendor` (which restores upstream's files from
`vendor.lock.yaml`) before an org-tier stack. `component.yaml` `mixins:` aren't
used: Atmos 1.235.1 silently skips local-file mixins. `stacks/mixins/` is for
YAML stack-import fragments only.

## Policy (ADR 0001 D6, D17; `docs/policy-and-tenancy.md`)

- Rego lives in `stacks/schemas/opa/{stack,plan,ci}/`. Every `deny` rule has a
  `# METADATA` block citing a control in `compliance/controls.yaml` and a
  SOC 2 criterion it supports; `docs/compliance.md` is generated from both.
  A stack rule also lists the profiles it runs under (`custom.profiles`:
  `[soc2]`, `[cis-level1]`, or `[]` for every stack); the CIS mapping check
  credits only rules that run under `cis-level1`.
- Every deploy stack imports `mixins/policy` (or `mixins/compliance/soc2`).
  `atmos validate stacks` does **not** run these rules; `atmos catalog policy`
  does. `settings.compliance` is a map (`{soc2: true}`), never a list.
- The cluster components' shared inputs (D3) live in
  `components/terraform/test/cluster-interface/variables.shared.tf`. Change them
  there and in `stacks/catalog/k8s/baseline.yaml`, then run
  `./scripts/check-interface.sh --write`; never edit a component's copy.
- `kubernetes_version` must be a quoted minor listed in
  `compliance/k8s-support.yaml` (D5), which the stack rules load as data
  through `module_paths` in `stacks/mixins/policy.yaml`.
- Accepted gaps go in `compliance/exceptions.yaml` with control IDs, an owner
  and an expiry within a year; an expired entry fails CI.

## Stacks model

- `stacks/catalog/<cloud>/<name>.yaml` (catalog-owned) and
  `stacks/catalog/<name>/defaults.yaml` (legacy) — reusable per-component config
  (default vars + `metadata`). **Imported, never deployed directly** (excluded
  as top-level stacks in `atmos.yaml`). `stacks/mixins/` holds the policy and
  compliance mixins every deploy stack imports.
- `stacks/deploy/**` — the only top-level (deployable) stacks; they `import:` the
  catalog entries and fill in concrete tenant/environment/stage values.
  `aws/floci.yaml` (`ci-use1-floci`) and `test.yaml` (`ci-use1-test`, the
  offline fixtures under `components/terraform/test/`) are CI's stacks. Stack
  names resolve via `name_pattern: {tenant}-{environment}-{stage}` (e.g.
  `core-use1-sandbox`).

## Vendoring (legacy components only)

`docs/vendoring.md` covers both mechanisms. The legacy AWS components use the
`atmos vendor pull` + `component.yaml` path: `vendor.lock.yaml` records exactly
what was pulled, and the files land in a fixed directory. The inline `source`
provisioner (declared in stack config, auto-vendored) is the other.
Template-var casing differs between the two (`{{ .version }}` inline vs
`{{ .Version }}` in `vendor.yaml`/`component.yaml`). Catalog-owned components
are never vendored here; adopters vendor them from this repo by tag (D1).

## Bootstrap & dependency order

Components are layered (`README.md` "Foundational layer"): Tier 0
the state backend (`aws/tfstate-backend` for new stacks) is needed by
everyone; Tier 1 legacy org components
(`organization`, `organizational-unit`, `account`, `account-map`) are opt-in for
multi-account orgs. Deploy order:
`tfstate-backend → organization → organizational-unit → account → account-map`.
Cold-starting remote state is a chicken-and-egg: the backend is created with
**local** state, then migrated into itself (`docs/bootstrap.md`). The
catalog-owned `aws/tfstate-backend` replaces the legacy one for new stacks.
`atmos.yaml` keeps `auto_generate_backend_file: false` (Atmos refuses to
generate one for a stack without `backend_type`, and the sandbox and test
stacks keep local state); only the Floci stack has a backend, and the smoke
turns generation on for it with
`ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE=true`. The state move
needs `ATMOS_COMPONENTS_TERRAFORM_INIT_RUN_RECONFIGURE=false`.
The smoke's second plan after each apply must show no changes; an attribute
an emulator doesn't keep is an `emulator-gap` exception.

Note the Cloud Posse reference-architecture coupling: most legacy components' provider
assumes a role derived from `account-map` remote state, and some read other
components via remote state. This is why Floci can only plan the leaf S3/EC2
components, not the Organizations-based ones (Floci doesn't emulate AWS
Organizations).

## Making changes

- **Branch + PR** for changes; don't commit directly to `main`.
- **Keep a PR to about 20 changed files.** The required `review-pr` check
  fails unless the AI review reads every changed file, and on larger PRs it
  often doesn't. Split a step into stacked PRs instead (the ADR's plan does).
- **Conventional commits are required** — release-please derives the version and
  CHANGELOG from them (`CONTRIBUTING.md`). `feat:` → minor, `fix:` → patch,
  `docs:`/`chore:`/`ci:`/`refactor:` → no release, `feat!:`/`BREAKING CHANGE:` →
  bump. Merging the auto-generated Release PR tags `vX.Y.Z`. Consumers pin to tags.
- Dependabot (`.github/dependabot.yml`) keeps GitHub Actions and catalog-owned
  providers (`components/terraform/{aws,azure,gcp}/*`) current.
  `upstream-drift` (`atmos catalog drift`) watches what it can't see: the
  emulator images, every `.tool-versions` pin, the Atmos image and the legacy
  provider constraint.
- **Don't bump legacy components' upstream tags** (`component.yaml`
  `version`). They're frozen until replaced or retired (ADR 0001, D2), except
  for a security fix or if one stops working on the pinned engines or
  provider. The drift report lists newer tags as `frozen`, not as drift.

## Review guidelines

For AI code review (Codex reads this section; CodeRabbit and the required
`review-pr` check read the whole file). Report bugs, security regressions and
contradictions with ADR 0001 or the docs; skip style the linters check, and
never approve or request changes.

- Flag anything that widens a security control (an exception, a trusted
  image, a Rego or Gatekeeper rule, workflow permissions, a public endpoint, a
  secret in Terraform state) unless the PR says why.
- Catalog-owned components: provider resources only, an input validation per
  test `run`, and a test or plan rule for each security setting (see
  "Catalog-owned components").
- Rego: every `deny` has `# METADATA` citing a control and a SOC 2 criterion;
  stack rules list `custom.profiles`; `custom.clouds` claims only clouds the
  rule fully checks. A rule must deny, never raise an evaluation error (such
  as a function with several outputs).
- `compliance/exceptions.yaml`: a reason, an owner, an expiry within a year,
  the fields its kind requires, and no broader than the gap.
- Workflows: no `pull_request_target`, actions pinned to a full commit SHA,
  the least token permissions, no cloud credentials, nothing that merges or
  approves a PR.
- Legacy component tags stay frozen; engine and provider pins match
  `.tool-versions` and `docs/versions.md`.
