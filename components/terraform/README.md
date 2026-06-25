# Components

Terraform / OpenTofu **root modules** live here, one directory per component
(e.g. `components/terraform/vpc/`), following the Single Responsibility Principle.

## This catalog is JIT-vendored

Under [just-in-time vendoring](../../docs/vendoring.md) this directory stays
**empty in git**. Component code is fetched on demand at `plan`/`apply` time (or
in CI) from canonical upstream sources and materialized into a git-ignored
location (`.workdir/` for the inline `source` provisioner, or a git-ignored
`components/terraform/<name>/` for `atmos vendor pull`). The source of truth is
the `source` declaration in `stacks/catalog/<name>/defaults.yaml`, not committed
`.tf` files.

Two things *may* be committed under a component directory here:

- a `README.md`, and
- a `component.yaml` manifest (if you drive vendoring per-component).

Everything else is git-ignored (see `.gitignore`). Authored (non-vendored)
components are the exception — if you write one by hand, un-ignore it explicitly.

CI materializes and validates a representative component under the pinned
**Terraform** 1.14.x engine (the `governance` workflow executes the version
override merge end-to-end). OpenTofu is pinned in `.tool-versions` but is not
currently run in CI — see the repo README.
