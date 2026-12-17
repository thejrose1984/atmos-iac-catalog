# Components

Terraform / OpenTofu **root modules** live here. There are two kinds
([ADR 0001](../../docs/adr/0001-multi-cloud-secure-kubernetes.md), D2):

| | Catalog-owned | Legacy vendored |
|---|---|---|
| Path | `components/terraform/{aws,azure,gcp}/<name>/` | `components/terraform/<name>/` |
| In git | the HCL itself: `versions.tf`, `opentofu.tofu`, `*.tf`, `tests/*.tftest.hcl` | only `component.yaml` (the pinned upstream source) and `README.md` |
| Code comes from | this repo, written against provider resources | Cloud Posse, pulled by `make vendor` into this git-ignored directory |
| Version pins | `versions.tf` and `opentofu.tofu` (D4) | overlay override files copied in by `make vendor` (D5) |

New components are catalog-owned. Legacy components (`organization`,
`organizational-unit`, `account`, `account-map`, `vpc`,
`vpc-flow-logs-bucket`, `tfstate-backend`) stay as they are until replaced or
retired (ADR 0002 decides the Organization tier).

See [`docs/versions.md`](../../docs/versions.md) for the version rules and
[`docs/vendoring.md`](../../docs/vendoring.md) for vendoring.

CI checks every catalog-owned component's `versions.tf` and `opentofu.tofu`
(`scripts/check-versions.sh`), and the `governance` workflow runs a legacy
component's override merge on both Terraform and OpenTofu.
