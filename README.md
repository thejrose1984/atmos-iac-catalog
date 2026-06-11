# atmos-iac-catalog

A **vendorable catalog** of reusable [Atmos](https://atmos.tools) components and
stack configurations. This repository is a *source* — it holds no live state and
deploys nothing on its own. Downstream Atmos projects pull pieces of it in with
`atmos vendor pull`.

Components are intentionally **engine-agnostic**: they are written in plain HCL
that plans and applies identically under either [OpenTofu](https://opentofu.org)
or [Terraform](https://www.terraform.io). The choice of engine (`command: tofu`
vs `command: terraform`) is made by the consuming project, not here.

> **Status: scaffolding.** The structure, config, and CI are in place but no
> components have been added yet. See [Next steps](#next-steps).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── components/
│   └── terraform/                   # Component root modules (the vendorable units) — empty
├── stacks/
│   ├── catalog/                     # Reusable per-component default manifests — empty
│   └── deploy/                      # Top-level deployable/validation stacks — empty
├── examples/
│   └── consumer/
│       └── vendor.yaml              # How a DOWNSTREAM repo vendors from this catalog
├── docs/
│   └── vendoring.md                 # Vendoring walkthrough
└── .github/workflows/validate.yml   # fmt + atmos validate + dual-engine component validation
```

> `components/terraform/` is the conventional Atmos path and holds the module
> regardless of which engine (OpenTofu or Terraform) ultimately runs it. Each
> directory mirrors a `stacks/catalog/<name>/` entry.

## What "vendorable" means here

Other repositories declare a `vendor.yaml` that points at this catalog and run
`atmos vendor pull` to copy components into their own `components/terraform/`
directory at a pinned version (a git tag). They then import the matching stack
catalog (e.g. `catalog/<component>/defaults`) to get sane defaults.

See [`docs/vendoring.md`](docs/vendoring.md) for the full walkthrough and
[`examples/consumer/vendor.yaml`](examples/consumer/vendor.yaml) for a concrete
manifest.

## Next steps

This is scaffolding; the next milestones are:

1. **Add the first component** — author a root module under
   `components/terraform/<name>/`, or vendor a canonical upstream one.
2. **Add its catalog defaults** — `stacks/catalog/<name>/defaults.yaml`.
3. **Add a validation stack** — a top-level `stacks/deploy/*.yaml` that imports
   the catalog, so `atmos validate stacks` and CI exercise the real import chain.
4. **Cut `v0.1.0`** — tag the catalog so consumers can pin to it.

## Versioning

Consumers pin to **git tags**, so this catalog is released by tagging
(`vMAJOR.MINOR.PATCH`). Treat a component's variables and outputs as its public
contract and bump versions accordingly. Until the first tag, vendoring against
`main` works but is unpinned and discouraged for anything but experimentation.

## Local development

Components are validated against **both** OpenTofu and Terraform in CI (see
[`.github/workflows/validate.yml`](.github/workflows/validate.yml)). Locally:

```bash
# Format check (canonical and identical across engines)
tofu fmt -recursive -check    # or: terraform fmt -recursive -check

# Validate the Atmos stack/import layer (once stacks exist under stacks/deploy/)
atmos validate stacks

# Validate a component directly under either engine (once components exist)
tofu      -chdir=components/terraform/<name> init -backend=false && tofu      -chdir=components/terraform/<name> validate
terraform -chdir=components/terraform/<name> init -backend=false && terraform -chdir=components/terraform/<name> validate
```

`atmos.yaml` defaults to `command: terraform`. Switch engine without editing the
file via `ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos <cmd>`.
