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
  default variables (`stacks/catalog/<name>/`), version-governance overlays, and
  the tooling to vendor + validate them.

So when a component's `.tf` isn't on disk, that's expected — run `make vendor`
(or `atmos vendor pull -c <name>`) to materialize it. Don't go looking for
committed module code.

## Common commands

```bash
make tools      # optional: pre-install every CLI in .tool-versions (Atmos otherwise auto-installs)
make vendor     # JIT-vendor every component + copy the version overlay in
make lint       # version-policy lint + OPA tests + workflow rule (offline; no AWS/network needed)
make policy     # just the OPA tests and the workflow rule
make scan       # Trivy: pinned images and catalog-owned HCL (needs network)
make validate   # atmos validate stacks
make help       # list targets

atmos vendor pull -c <name>          # vendor a single component
ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos <cmd>   # run a single command on OpenTofu instead of terraform
```

The Terraform/OpenTofu engines are managed by **Atmos's toolchain** (`toolchain:`
in `atmos.yaml`), pinned in `.tool-versions` (`terraform 1.17.3`, `opentofu
1.13.11`) — not tfenv. Atmos's toolchain names OpenTofu `opentofu`
(`atmos toolchain exec opentofu -- …`), not `tofu`. Atmos **auto-installs**
the pinned engine into `.tools/`
(git-ignored), but a component run only knows it needs the engine when the stack
declares a **`dependencies.tools`** block — the deploy stacks
(`stacks/deploy/*.yaml`) pin `terraform`/`opentofu` there (must match
`.tool-versions`; `check-versions.sh` asserts it). Without that, `atmos terraform
plan` falls back to a bare `$PATH` lookup and fails. `atmos toolchain exec`
auto-installs without the declaration; `make tools` only pre-warms. Every other
CLI is pinned in `.tool-versions` too, with an alias to its Aqua package under
`toolchain.aliases` in `atmos.yaml` (tflint, trivy and velero keep the tag's
`v`; the Atmos floor needs it). CI (`.github/workflows/validate.yml`) runs
`terraform fmt -check`, `atmos validate stacks`, `scripts/check-versions.sh`,
the OPA tests and `scripts/check-workflows.sh`; its `test-engines` job runs both
engines on Atmos's `use` and its floor (`version.constraint.require`, 1.235.0).
`scan.yml` runs Trivy; accepted findings go only in `compliance/exceptions.yaml`.
Run `make lint && make validate` before pushing.

Local Floci emulator loop (run a real `terraform plan` with no AWS account — see
`docs/floci-local.md`):

```bash
make floci-up                          # atmos emulator up aws -s $STACK (127.0.0.1:4566)
make floci-plan                        # vendor + provider-swap + plan vpc-flow-logs-bucket
make floci-plan COMPONENT=x STACK=y    # another component/stack
make floci-down
```

Floci is an **Atmos emulator component**, not a hand-run container: each cloud's
emulator is declared in `stacks/catalog/emulator/{aws,azure,gcp}.yaml` (driver
`floci/aws|az|gcp`, image pinned by digest, port bound to 127.0.0.1) and imported
by the sandbox stacks; `atmos emulator up|down <name> -s <stack>` starts and stops
it (`up` waits until healthy). This needs Atmos >= 1.235.0 (the floor): an older
installed `atmos` stops with "requires Atmos >= 1.235.0" instead of switching to
`use`, so upgrade it.

## Version governance (the central non-obvious mechanism)

ADR 0001 D4/D5 (`docs/versions.md`): engines and providers are pinned at
their latest stable release, and **both Terraform and OpenTofu are tested**.
Terraform `1.17.3` / components `~> 1.17.0`; OpenTofu `1.13.11` / `~> 1.13.0`;
AWS `~> 6.75`, azurerm `~> 5.16`, google `~> 8.12`.

- **OpenTofu reads `required_version` only from `.tofu` files**, and Terraform
  ignores `.tofu` files. Catalog-owned components
  (`components/terraform/{aws,azure,gcp}/*`, committed HCL) keep the only
  `required_providers` block plus Terraform's pin in `versions.tf`, and only
  OpenTofu's pin in `opentofu.tofu`.
- **Legacy vendored components** keep the override mechanism: `make vendor`
  copies `overlays/catalog-versions.tf` in as `catalog-versions_override.tf`
  (merges per provider, replacing upstream's aws constraint and stale `< 6.0.0`
  caps; a plain second file would fail `init`) and `overlays/opentofu.tofu` as
  `opentofu_override.tofu`.
- **`scripts/check-versions.sh`** (offline, `make lint`) checks everything
  against `.tool-versions`; `scripts/test-check-versions.sh` tests the lint.
  **`scripts/check-override-merge.sh`** (`make govcheck`) runs the merge on
  both engines.

To move a pin, change `.tool-versions`, the deploy stacks' `dependencies.tools`,
the overlays and every catalog-owned `versions.tf`/`opentofu.tofu` together;
the lint fails until they agree.

## `overlays/` vs `stacks/mixins/` (don't confuse them)

- **`overlays/`** holds HCL files copied into vendored components. **There is no
  Atmos "overlays" feature** — the copy is a plain `cp` in the `make vendor` /
  `make floci-plan` targets. The native Atmos equivalent is the `mixins:` key in
  `component.yaml`. `catalog-versions.tf` is `mixins:`-migratable (it only adds a
  file); `floci-provider.tf` is **not**, because `floci-plan` must *delete* the
  Cloud Posse `provider.tf` first and `mixins` cannot delete files.
- **`stacks/mixins/`** is reserved for true YAML Atmos mixins (stack `import:`
  fragments) — currently just a README.

## Stacks model

- `stacks/catalog/<name>/defaults.yaml` — reusable per-component config (default
  vars + `source`/`metadata`). **Imported, never deployed directly** (excluded as
  top-level stacks in `atmos.yaml`).
- `stacks/deploy/**` — the only top-level (deployable) stacks; they `import:` the
  catalog entries and fill in concrete tenant/environment/stage values. Stack
  names resolve via `name_pattern: {tenant}-{environment}-{stage}` (e.g.
  `core-use1-sandbox`).

## Two vendoring mechanisms

`docs/vendoring.md` covers both. Preferred is the inline `source` provisioner
(declared in the stack config; Atmos auto-vendors). **Version-governed AWS
components deliberately use the `atmos vendor pull` + `component.yaml` path
instead**, because the overlay needs a deterministic vendored directory to copy
into. Template-var casing differs between the two (`{{ .version }}` inline vs
`{{ .Version }}` in `vendor.yaml`/`component.yaml`).

## Bootstrap & dependency order

Components are layered (`README.md` "Foundational layer"): Tier 0
`tfstate-backend` is needed by everyone; Tier 1 org components
(`organization`, `organizational-unit`, `account`, `account-map`) are opt-in for
multi-account orgs. Deploy order:
`tfstate-backend → organization → organizational-unit → account → account-map`.
Cold-starting remote state is a chicken-and-egg: the backend is created with
**local** state, then migrated into itself (`docs/bootstrap.md`).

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
- Dependabot (`.github/dependabot.yml`) keeps GitHub Actions, the emulator
  images and catalog-owned providers (`components/terraform/{aws,azure,gcp}/*`)
  current; it never sees the legacy vendored components, which
  `upstream-drift` watches with every `.tool-versions` pin and Atmos.
