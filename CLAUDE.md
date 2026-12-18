# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is (read this first)

This is a **vendorable, JIT-first [Atmos](https://atmos.tools) catalog**. It ships
**curated configuration, not Terraform code**:

- **No Terraform (`.tf`) is committed.** Component code is vendored just-in-time
  from upstream (mostly Cloud Posse) at `plan`/`apply` or in CI, into a
  **git-ignored** location. In `components/terraform/<name>/`, only the
  `component.yaml` manifest (pinned source repo + version) and `README.md` are in
  git — the `.tf` files appear there only after a vendor pull and must never be
  committed (see `.gitignore`).
- What the repo actually contains: per-component `source` declarations + curated
  default variables (`stacks/catalog/<name>/`), the version policy Atmos writes in, and
  the tooling to vendor + validate them.

So when a component's `.tf` isn't on disk, that's expected — run
`atmos catalog vendor` (or `atmos catalog vendor <name>`) to materialize it.
Don't go looking for committed module code.

## Common commands

Everything is Atmos: the IaC, the emulators and every tool. There is no
Makefile. The tasks are custom commands in `.atmos.d/commands.yaml`, and CI
runs the same commands.

```bash
atmos catalog vendor [name]   # JIT-vendor legacy components, verify against vendor.lock.yaml
atmos catalog validate        # stacks, workflows (actionlint), committed HCL fmt on both engines (offline)
atmos catalog lint            # version-policy + cluster-interface lints, and every `policy` check (offline)
atmos catalog policy          # OPA tests, workflow rule, stack policy, exceptions, controls, CIS, matrix
atmos catalog matrix          # regenerate docs/compliance.md after changing a rule or control
atmos catalog test            # mocked tests + fixtures: terraform test + lint, plan policy (no cloud)
atmos catalog smoke           # Floci up, bootstrap aws/tfstate-backend, plan legacy components, Floci down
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
- Accepted gaps go in `compliance/exceptions.yaml` with control IDs, an owner
  and an expiry within a year; an expired entry fails CI.

## Stacks model

- `stacks/catalog/<name>/defaults.yaml` — reusable per-component config (default
  vars + `source`/`metadata`). **Imported, never deployed directly** (excluded as
  top-level stacks in `atmos.yaml`).
- `stacks/deploy/**` — the only top-level (deployable) stacks; they `import:` the
  catalog entries and fill in concrete tenant/environment/stage values.
  `aws/floci.yaml` (`ci-use1-floci`) and `test.yaml` (`ci-use1-test`, the
  offline fixtures under `components/terraform/test/`) are CI's stacks. Stack
  names resolve via `name_pattern: {tenant}-{environment}-{stage}` (e.g.
  `core-use1-sandbox`).

## Two vendoring mechanisms

`docs/vendoring.md` covers both. Preferred is the inline `source` provisioner
(declared in the stack config; Atmos auto-vendors). **Version-governed AWS
components deliberately use the `atmos vendor pull` + `component.yaml` path
instead**: they predate it, `vendor.lock.yaml` records exactly what was
pulled, and the generated files land in a fixed directory. Template-var casing differs between the two (`{{ .version }}` inline vs
`{{ .Version }}` in `vendor.yaml`/`component.yaml`).

## Bootstrap & dependency order

Components are layered (`README.md` "Foundational layer"): Tier 0
`tfstate-backend` is needed by everyone; Tier 1 org components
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

Note the Cloud Posse reference-architecture coupling: most components' provider
assumes a role derived from `account-map` remote state, and some read other
components via remote state. This is why Floci can only plan the leaf S3/EC2
components, not the Organizations-based ones (Floci doesn't emulate AWS
Organizations).

## Making changes

- **Branch + PR** for changes; don't commit directly to `main`.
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
