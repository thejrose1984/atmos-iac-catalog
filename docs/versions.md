# Version policy

The rules are in [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md), D4
and D5. In short: every engine and provider is pinned at its latest stable
release, and both Terraform and OpenTofu are tested.

| | Pinned to | Where |
|---|---|---|
| Terraform | `1.17.3` exactly; components require `~> 1.17.0` | `.tool-versions`; `versions.tf` |
| OpenTofu | `1.13.14` exactly; components require `~> 1.13.0` | `.tool-versions`; `opentofu.tofu` |
| AWS provider | `~> 6.75` | `versions.tf` of the AWS components |
| azurerm | `~> 5.16` | `versions.tf` of the Azure components |
| google, google-beta | `~> 8.12` | `versions.tf` of the GCP components |
| Every other CLI (tflint, OPA, Trivy, zizmor, uv, jq, kubectl, Helm, helmfile, Velero, promtool, gator, cosign, notation) | one exact version each | `.tool-versions`, with an alias to its Aqua package in `atmos.yaml`; the same version in each `atmos catalog` command's `dependencies.tools` (`.atmos.d/commands.yaml`) |
| [Checkov pilot](rendered-checkov.md) | 3.4.20, Linux x86_64 on CPython 3.12 | `scripts/atmos/checkov.txt` hashes every wheel. See `checkov-wheel-install` in the exception catalog. |
| Atmos | `use` is the version developed against; `require` is the floor (`>= 1.235.0`) | `atmos.yaml`; the image CI installs (`.github/actions/setup-atmos`, `ghcr.io/cloudposse/atmos` pinned by digest); `validate.yml`'s test-engines matrix |

Floors sit at the latest stable minor and ceilings at the next major. A new
minor or major is adopted in its own PR once the checks pass on both engines;
falling behind needs an entry in the exceptions file with an owner and an
expiry.

## Where each engine reads its pin

OpenTofu enforces `required_version` only from `.tofu` files, and Terraform
ignores `.tofu` files entirely (ADR 0001, "OpenTofu behavior"). So each
component has `versions.tf`, with the only `required_providers` block and
Terraform's `required_version`, and `opentofu.tofu`, with only OpenTofu's
`required_version`. The different base name keeps `opentofu.tofu` from
shadowing `versions.tf`, so both engines read the providers from one place.

Lock files aren't committed: the two registries record different hashes, and
adopters resolve their own.

## How it's enforced

1. **Pins** in [`.tool-versions`](../.tool-versions). Atmos's managed
   toolchain installs and runs them, so local runs and CI use the same
   binaries. Deploy stacks declare both engines in `dependencies.tools` so
   `atmos terraform` installs them too.
2. **Lint**: [`scripts/check-versions.sh`](../scripts/check-versions.sh)
   (`atmos catalog lint`, and the `validate` workflow), offline. It checks the
   exact pins, each deploy stack's and
   each `atmos catalog` command's `dependencies.tools`,
   and every component's and test fixture's `versions.tf` and
   `opentofu.tofu`
   (one `required_providers` block, the pinned minors, no other `.tofu` file,
   no committed lock file, and one `~> MAJOR.MINOR` constraint per provider
   across the catalog). It also checks
   every other tool has one exact version and an `atmos.yaml` alias, and that
   CI installs Atmos's `use` (the setup-atmos action's image) while the
   `validate` test-engines matrix runs both `use` and the floor, each image
   pinned by one digest.
   [`scripts/test-check-versions.sh`](../scripts/test-check-versions.sh) tests
   the lint against good and bad trees.
3. **Drift**:
   [`scripts/check-upstream-versions.sh`](../scripts/check-upstream-versions.sh)
   (`atmos catalog drift`, and the scheduled `upstream-drift` workflow) opens an issue
   when any `.tool-versions` pin or the Atmos version falls behind its newest
   release, or a provider's newest minor is
   above the catalog's floor, or an emulator image in
   `stacks/catalog/emulator/` has a newer release. Dependabot covers GitHub
   Actions and the components' provider floors.
4. **Engines**: the `validate` workflow's `test-engines` job runs each engine on
   Atmos's `use` and on its floor: `atmos catalog test` (`atmos terraform test`
   and `lint` of the mocked fixture
   [`components/terraform/test/write-only`](../components/terraform/test/write-only),
   an ephemeral value written through a write-only attribute, D17), then
   `atmos catalog smoke` (the AWS components applied in the Floci stack on the
   pinned emulator). Each writes its results to the job summary. The
   ruleset on `main` requires `engines-passed`, which requires all four engine/version
   combinations and both [isolated EKS probes](ci-emulators.md#isolated-eks-on-floci).

## Upgrading

- **A provider minor:** raise the constraint in every `versions.tf` in one PR.
  The lint fails until they agree.
- **An engine patch:** bump `.tool-versions`, the deploy stacks'
  `dependencies.tools` and the `atmos catalog validate` command's.
- **An engine minor:** as a patch, plus the `required_version` in every
  `versions.tf` or `opentofu.tofu` (and the test fixtures').
- **Another tool:** bump its line in `.tool-versions` and in every
  `atmos catalog` command that declares it. tflint, Trivy and Velero keep
  their tag's `v` (`v0.66.0`), which every Atmos since 1.221 installs.
- **Atmos:** bump `version.use` in `atmos.yaml`, the setup-atmos action's
  default image (tag and digest:
  `docker buildx imagetools inspect ghcr.io/cloudposse/atmos:<version>`) and
  the first entry, and its `include` image, of `validate.yml`'s test-engines
  matrix. Raise the floor (`require` and the matrix's second entry and image)
  only in its own PR, when the catalog starts using a newer feature.
