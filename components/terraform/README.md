# Components

Terraform / OpenTofu **root modules**, in `<cloud>/<name>/`. Each is committed
code, written in this repo against provider resources
([ADR 0001](../../docs/adr/0001-multi-cloud-secure-kubernetes.md), D2):
`versions.tf` and `opentofu.tofu` (the version pins, D4), `*.tf`, and
`tests/*.tftest.hcl` (mocked tests, D7).

`test/<name>/` holds the catalog's test fixtures: committed HCL in the same
layout, run offline with mocked providers by `atmos catalog test` (`atmos
terraform test` and `lint`) in the `ci-use1-test` stack
(`stacks/deploy/test.yaml`).

`scripts/check-versions.sh` (`atmos catalog lint`) checks every component's and
fixture's `versions.tf` and `opentofu.tofu`. See
[`docs/versions.md`](../../docs/versions.md) for the version rules and
[`docs/vendoring.md`](../../docs/vendoring.md) for using a component from your
own repo.
