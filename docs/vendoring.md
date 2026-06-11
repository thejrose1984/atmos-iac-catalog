# Vendoring from this catalog

This catalog is a *source*. Downstream ("consuming") Atmos projects copy
components out of it at a pinned version using `atmos vendor pull`. This page
walks through the consumer side.

## 1. Declare a vendor manifest

In the **consuming** repo, add a `vendor.yaml` at the project root. See
[`examples/consumer/vendor.yaml`](../examples/consumer/vendor.yaml) for a
ready-to-copy version:

```yaml
apiVersion: atmos/v1
kind: AtmosVendorConfig
metadata:
  name: atmos-iac-catalog-consumer
spec:
  sources:
    - component: "example"
      source: "github.com/thejrose1984/atmos-iac-catalog.git//components/terraform/example?ref={{ .Version }}"
      version: "0.1.0"
      targets:
        - "components/terraform/example"
      included_paths:
        - "**/*.tf"
        - "**/*.md"
```

Key points:

- `source` uses [go-getter](https://github.com/hashicorp/go-getter) syntax.
  `//` separates the repository from the subdirectory; `?ref=` pins to a git
  tag, branch, or commit.
- `version` is interpolated into `{{ .Version }}`. **Always pin to a tag** for
  reproducible builds — vendoring against `main` is unpinned and can change
  underneath you.
- `targets` is where the files land in the consuming repo.

## 2. Pull the components

```bash
atmos vendor pull            # pull everything in vendor.yaml
atmos vendor pull -c example # pull a single component
```

The component now lives at `components/terraform/example/` in the consumer and
is committed there — vendoring produces real files, not a runtime dependency.

## 3. Import the stack catalog

Copy or reference the matching stack defaults so you inherit catalog defaults
instead of hand-writing them:

```yaml
# stacks/deploy/dev.yaml (in the consuming repo)
import:
  - catalog/example/defaults

components:
  terraform:
    example:
      vars:
        name: dev-example
```

## 4. Upgrading

Bump the `version` in `vendor.yaml` to a newer tag and re-run
`atmos vendor pull`. Review the resulting diff like any other dependency
upgrade — a component's variables and outputs are its public contract.

## Choosing the engine

Components here are engine-agnostic. The consuming project decides whether to run
OpenTofu or Terraform via its own `atmos.yaml`:

```yaml
components:
  terraform:
    command: tofu   # or "terraform"
```
