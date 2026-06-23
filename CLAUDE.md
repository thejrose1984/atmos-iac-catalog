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
make tools      # optional: pre-install the pinned engines (Atmos otherwise auto-installs)
make vendor     # JIT-vendor every component + copy the version overlay in
make lint       # version-policy lint (offline; no AWS/network needed)
make validate   # atmos validate stacks
make help       # list targets

atmos vendor pull -c <name>          # vendor a single component
ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos <cmd>   # run a single command on OpenTofu instead of terraform
```

The Terraform/OpenTofu engines are managed by **Atmos's toolchain** (`toolchain:`
in `atmos.yaml`), pinned in `.tool-versions` (`terraform 1.14.9`, `opentofu
1.12.3`) — not tfenv. Atmos **auto-installs** the pinned engine into `.tools/`
(git-ignored), but a component run only knows it needs the engine when the stack
declares a **`dependencies.tools`** block — the deploy stacks
(`stacks/deploy/*.yaml`) pin `terraform`/`opentofu` there (must match
`.tool-versions`; `check-versions.sh` asserts it). Without that, `atmos terraform
plan` falls back to a bare `$PATH` lookup and fails. `atmos toolchain exec`
auto-installs without the declaration; `make tools` only pre-warms. CI (`.github/workflows/validate.yml`) runs
`terraform fmt -check` over `overlays/` via `atmos toolchain exec` (which
auto-installs terraform), `atmos validate stacks`, then
`scripts/check-versions.sh`. Run `make lint && make validate` before pushing.

Local Floci emulator loop (run a real `terraform plan` with no AWS account — see
`docs/floci-local.md`):

```bash
make floci-up                          # start emulator (Docker) on :4566
make floci-plan                        # vendor + provider-swap + plan vpc-flow-logs-bucket
make floci-plan COMPONENT=x STACK=y    # another component/stack
make floci-down
```

## Version governance (the central non-obvious mechanism)

Every AWS component is pinned to **Terraform 1.14.x** and **AWS provider `~> 5.0`**.
This matters because upstream Cloud Posse components constrain AWS as `>= 5.0`
with **no upper bound**, so a plain `terraform init -upgrade` would jump to
provider 6.x. The cap is enforced three ways (`docs/versions.md`):

1. **Overlay** — `overlays/catalog-versions.tf` is *copied into each vendored
   component* by `make vendor` **as a Terraform override file**
   (`catalog-versions_override.tf`). A module may declare `required_providers`
   only once, so a plain second file would fail `init`; the override instead
   merges per-provider, replacing the `aws` constraint without editing upstream
   `versions.tf`. (Preventive.)
2. **Toolchain pin** — `.tool-versions` pins `terraform 1.14.9` (and `opentofu
   1.12.3`); Atmos's managed toolchain runs them, and CI installs the same.
3. **`scripts/check-versions.sh`** — asserts the pin, the overlay bounds, and that
   every component has a `component.yaml`. Offline. (Detective.)

To intentionally move off these bounds, edit `overlays/catalog-versions.tf` **and**
`.tool-versions` together — the lint checks both.

## `overlays/` vs `mixins/` (don't confuse them)

- **`overlays/`** holds HCL files copied into vendored components. **There is no
  Atmos "overlays" feature** — the copy is a plain `cp` in the `make vendor` /
  `make floci-plan` targets. The native Atmos equivalent is the `mixins:` key in
  `component.yaml`. `catalog-versions.tf` is `mixins:`-migratable (it only adds a
  file); `floci-provider.tf` is **not**, because `floci-plan` must *delete* the
  Cloud Posse `provider.tf` first and `mixins` cannot delete files.
- **`mixins/`** is reserved for true YAML Atmos mixins (stack `import:` fragments)
  — currently just a README.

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
- Dependabot keeps GitHub Actions current (`.github/dependabot.yml`); the
  `terraform` ecosystem is intentionally **not** enabled (it would fight the
  version policy).
