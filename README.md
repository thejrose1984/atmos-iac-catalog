# atmos-iac-catalog

A **vendorable catalog** of reusable [Atmos](https://atmos.tools) components and
stack configurations. This repository is a *source* — it holds no live state and
deploys nothing on its own. Downstream Atmos projects pull pieces of it in with
`atmos vendor pull`.

Components are intentionally **engine-agnostic**: they are written in plain HCL
that plans and applies identically under either [OpenTofu](https://opentofu.org)
or [Terraform](https://www.terraform.io). The choice of engine (`command: tofu`
vs `command: terraform`) is made by the consuming project, not here.

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── components/
│   └── terraform/                   # Component root modules (the vendorable units)
│       └── example/                 # A trivial, provider-free example component
├── stacks/
│   └── catalog/                     # Reusable stack manifests, imported by consumers
│       └── example/
│           └── defaults.yaml
├── examples/
│   └── consumer/
│       └── vendor.yaml              # How a DOWNSTREAM repo vendors from this catalog
└── docs/
    └── vendoring.md                 # Vendoring walkthrough
```

> Note: `components/terraform/` is the conventional Atmos path and holds the
> module regardless of which engine (OpenTofu or Terraform) ultimately runs it.

## What "vendorable" means here

Other repositories declare a `vendor.yaml` that points at this catalog and run
`atmos vendor pull` to copy components into their own `components/terraform/`
directory at a pinned version (a git tag). They then import the matching stack
catalog (e.g. `catalog/example/defaults`) to get sane defaults.

See [`docs/vendoring.md`](docs/vendoring.md) for the full walkthrough and
[`examples/consumer/vendor.yaml`](examples/consumer/vendor.yaml) for a concrete
manifest.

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

# Validate the Atmos stack/import layer (uses the stacks/deploy/ CI fixture)
atmos validate stacks

# Validate a component directly under either engine
tofu      -chdir=components/terraform/example init -backend=false && tofu      -chdir=components/terraform/example validate
terraform -chdir=components/terraform/example init -backend=false && terraform -chdir=components/terraform/example validate
```

`atmos.yaml` defaults to `command: terraform`. Switch engine without editing the
file via `ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos <cmd>`.
