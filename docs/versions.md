# Version policy

All AWS Terraform components in this catalog are standardized on:

| | Pinned to | Latest in line (mid-2026) | Why not newer |
|---|---|---|---|
| Terraform | **`~> 1.14.0`** (1.14.x) | 1.14.9 | 1.15.x is GA; we standardize on the 1.14 line |
| AWS provider | **`~> 5.0`** (5.x) | 5.100.0 | **6.x is GA** — the cap is required, or `init` jumps to v6 |

## The problem this solves

Both Terraform 1.15 and AWS provider 6.x are generally available. The upstream
Cloud Posse components constrain the AWS provider as `>= 5.0.0` (no upper
bound), so a plain `terraform init -upgrade` would resolve to **6.50.0**. To keep
every AWS component on provider v5 we must add an **upper bound**.

Because components are JIT-vendored, we do not edit their `versions.tf`. Instead
we add a Terraform **override file** — `make vendor` copies the overlay in as
`catalog-versions_override.tf`. This matters: a module may declare
`required_providers` only **once**, so a plain second `.tf` would fail `init`
with *"A module may have only one required_providers configuration."* An override
file instead **merges per-provider** into the component's existing block —
replacing the `aws` version constraint with our cap while leaving its other
providers untouched. (`required_version` is likewise overridden to the 1.14 line.)

## How it's enforced (defense in depth)

1. **Constraints overlay** — [`overlays/catalog-versions.tf`](../overlays/catalog-versions.tf)
   declares `required_version = "~> 1.14.0"` and `aws = "~> 5.0"`. It is copied
   into each vendored component by `make vendor` (and CI) as a
   `catalog-versions_override.tf` override file. At `init` time it overrides the
   component's `aws` constraint → v5-latest, 1.14.x. This is the **preventive**
   control.
2. **Toolchain pin** — [`.tool-versions`](../.tool-versions) pins both engines
   (`terraform 1.14.9`, `opentofu 1.12.3`). Atmos's managed toolchain (`toolchain:`
   in [`atmos.yaml`](../atmos.yaml)) **auto-installs** and runs them on first use,
   so local dev and CI execute the same 1.14 engine — no tfenv/`setup-terraform`
   required. (`make tools` only pre-warms the install.)
3. **Policy lint** — [`scripts/check-versions.sh`](../scripts/check-versions.sh)
   (run in CI and via `make lint`) asserts the pin, the overlay bounds, and that
   every component declares a pinned `component.yaml`. This is the **detective**
   control and needs no network or AWS access.
4. **Executed-merge check** — [`scripts/check-override-merge.sh`](../scripts/check-override-merge.sh)
   (`make govcheck`, and the [`governance`](../.github/workflows/governance.yml)
   workflow) actually *runs* the merge: it vendors a leaf component, copies the
   overlay in, `init`/`validate`s under the pinned engine, and asserts the AWS
   provider resolved to **5.x, not 6.x**. Where the lint greps the overlay text,
   this proves the override holds against the real upstream module. Needs network
   but no AWS account (it swaps in the credential-free sandbox provider).
5. **Upstream drift detection** — [`scripts/check-upstream-versions.sh`](../scripts/check-upstream-versions.sh)
   (`make drift`, and the scheduled [`upstream-drift`](../.github/workflows/upstream-drift.yml)
   workflow) compares each component's pinned tag to the latest upstream tag and
   opens a tracking issue when a pin falls behind. The provider cap floats within
   v5, but the component pins are exact and Dependabot's `terraform` ecosystem is
   off — so this is what keeps the pins from rotting silently.

## Vendoring path for AWS components

To apply the overlay deterministically, AWS components use the **`atmos vendor
pull`** path (a `component.yaml` per component) rather than the inline-`source`
provisioner — the pull lands in a known directory we can overlay. It is still
JIT: the vendored `.tf` is git-ignored and pulled in the pipeline, never
committed. `make vendor` performs the pull-and-overlay; once the catalog is
tagged, the overlay can move to a native Atmos `mixins:` entry (see the commented
block in `components/terraform/vpc/component.yaml`).

## Upgrading

- **AWS provider within v5:** automatic — `~> 5.0` selects the latest 5.x on the
  next `init -upgrade`.
- **To AWS provider v6 / Terraform 1.15:** a deliberate change — bump the bounds
  in `overlays/catalog-versions.tf` and `.tool-versions`, then re-vendor and
  review.
