# atmos-iac-catalog

A **vendorable, JIT-first catalog** for [Atmos](https://atmos.tools). This
repository is a *source* of curated configuration — it holds no live state, and
crucially **no committed Terraform code**. Component code is vendored
[just-in-time](docs/vendoring.md): fetched on demand from canonical upstream
sources at `plan`/`apply` (or in CI) and materialized into a git-ignored
location. What this repo ships is *stack-catalog config* — per component, a
`source` declaration (where the code comes from, pinned by version) plus curated
default variables.

Components stay **engine-agnostic**: they plan and apply identically under either
[OpenTofu](https://opentofu.org) or [Terraform](https://www.terraform.io). The
engine (`command: tofu` vs `command: terraform`) is chosen by the consuming
project, not here.

> **Status: scaffolding.** Structure, config, and CI are in place but no catalog
> entries exist yet. See [Next steps](#next-steps).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── components/
│   └── terraform/                   # JIT target — stays empty in git (code vendored at runtime)
├── stacks/
│   ├── catalog/                     # Curated config: per-component `source` + default vars
│   └── deploy/                      # Top-level deployable/validation stacks — empty
├── examples/
│   └── consumer/
│       └── vendor.yaml              # How a DOWNSTREAM repo vendors from this catalog
├── docs/
│   └── vendoring.md                 # Vendoring walkthrough
└── .github/workflows/validate.yml   # fmt + atmos validate + dual-engine component validation
```

> Each `stacks/catalog/<name>/` entry mirrors a `components/terraform/<name>/`
> target, but under JIT the latter is populated only at runtime.

## How JIT vendoring works here

A catalog entry (`stacks/catalog/<name>/defaults.yaml`) declares an inline
`source` block — the upstream go-getter URI plus a pinned `version` — alongside
its default vars. Running `atmos terraform plan <name> -s <stack>` auto-vendors
the upstream module into a git-ignored working dir, then plans. Nothing is
committed. `atmos vendor pull` remains available as an explicit fallback.

Downstream projects vendor the curated **catalog YAML** from here and let their
own Atmos JIT-vendor the upstream Terraform at plan time. See
[`docs/vendoring.md`](docs/vendoring.md) for the full model and
[`examples/consumer/vendor.yaml`](examples/consumer/vendor.yaml) for a manifest.

## Next steps

This is scaffolding; the next milestones are:

1. **Add the first catalog entry** — `stacks/catalog/<name>/defaults.yaml` with
   an inline `source` (e.g. a Cloud Posse component, pinned by `version`) and
   curated default vars.
2. **Add a validation stack** — a top-level `stacks/deploy/*.yaml` that imports
   the catalog, so `atmos validate stacks` and CI exercise the real import chain.
3. **Verify JIT** — `atmos terraform source describe <name> -s <stack>` and
   confirm the materialization path matches `.gitignore`.
4. **Cut `v0.1.0`** — tag the catalog so consumers can pin to it.

## Versioning

Consumers pin to **git tags**, so this catalog is released by tagging
(`vMAJOR.MINOR.PATCH`). Treat a component's variables and outputs as its public
contract and bump versions accordingly. Until the first tag, vendoring against
`main` works but is unpinned and discouraged for anything but experimentation.

## Local development

Materialized components are validated against **both** OpenTofu and Terraform in
CI (see [`.github/workflows/validate.yml`](.github/workflows/validate.yml)).
Locally:

```bash
# Validate the Atmos stack/import layer, including inline `source` blocks
atmos validate stacks

# JIT-vendor a component, then validate it (once a catalog entry exists)
atmos terraform source pull <name> -s <stack>
atmos terraform validate     <name> -s <stack>
```

`atmos.yaml` defaults to `command: terraform`. Switch engine without editing the
file via `ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos <cmd>`.
