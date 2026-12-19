# Components

Terraform / OpenTofu **root modules** live here. There are two kinds
([ADR 0001](../../docs/adr/0001-multi-cloud-secure-kubernetes.md), D2):

| | Catalog-owned | Legacy vendored |
|---|---|---|
| Path | `components/terraform/{aws,azure,gcp}/<name>/` | `components/terraform/<name>/` |
| In git | the HCL itself: `versions.tf`, `opentofu.tofu`, `*.tf`, `tests/*.tftest.hcl` | only `component.yaml` (the pinned upstream source) and `README.md` |
| Code comes from | this repo, written against provider resources | Cloud Posse, pulled by `atmos catalog vendor` into this git-ignored directory |
| Version pins | `versions.tf` and `opentofu.tofu` (D4) | override files Atmos generates from `stacks/catalog/versions/legacy.yaml` (D5) |

New components are catalog-owned. The last legacy component is
`vpc-flow-logs-bucket`, which the next PR removes. `aws/network` and
`aws/tfstate-backend` replaced the others, and [ADR 0002](../../docs/adr/0002-retire-organization-tier.md) retired the
AWS Organization ones.

`test/<name>/` holds the catalog's test fixtures: committed HCL that follows
the catalog-owned layout, run offline with mocked providers by
`atmos catalog test` (`atmos terraform test` and `lint`) in the `ci-use1-test`
stack (`stacks/deploy/test.yaml`).

See [`docs/versions.md`](../../docs/versions.md) for the version rules and
[`docs/vendoring.md`](../../docs/vendoring.md) for vendoring.

CI checks every catalog-owned component's and test fixture's `versions.tf` and
`opentofu.tofu` (`scripts/check-versions.sh`), and the `governance` workflow
runs a legacy component's override merge on both Terraform and OpenTofu
(`atmos catalog govcheck`).
