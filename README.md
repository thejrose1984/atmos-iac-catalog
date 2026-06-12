# atmos-iac-catalog

A **vendorable, JIT-first catalog** for [Atmos](https://atmos.tools). This
repository is a *source* of curated configuration — it holds no live state, and
crucially **no committed Terraform code**. Component code is vendored
[just-in-time](docs/vendoring.md): fetched on demand from canonical upstream
sources at `plan`/`apply` (or in CI) and materialized into a git-ignored
location. What this repo ships is *stack-catalog config* — per component, a
`source` declaration (where the code comes from, pinned by version) plus curated
default variables.

AWS components are **version-governed**: standardized on **Terraform 1.14.x** and
**AWS provider v5** (`~> 5.0`) via a constraints overlay + CI lint — see
[`docs/versions.md`](docs/versions.md). (Terraform is the standardized engine for
this requirement; the OpenTofu CI leg was dropped since 1.14 is Terraform-specific
— easy to re-add as a compatibility check.)

> **Status: first component landing.** Scaffolding is in place and the first
> catalog entry — a SOC2-oriented AWS **vpc** (+ `vpc-flow-logs-bucket`) — is
> defined. See [`docs/soc2-vpc.md`](docs/soc2-vpc.md) and [Next steps](#next-steps).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── components/
│   └── terraform/                   # JIT target — only component.yaml manifests committed
│       ├── vpc/component.yaml        # pinned source @ v2.3.0 (code vendored at runtime)
│       └── vpc-flow-logs-bucket/component.yaml
├── mixins/
│   └── catalog-versions.tf          # version overlay: Terraform ~> 1.14, AWS ~> 5.0
├── stacks/
│   ├── catalog/                     # Curated config (default vars) per component
│   │   ├── vpc/
│   │   └── vpc-flow-logs-bucket/
│   └── deploy/example.yaml          # Non-prod example wiring vpc + flow-logs bucket
├── scripts/check-versions.sh        # deterministic version-policy lint
├── Makefile                         # `make vendor` / `make lint` / `make validate`
├── .terraform-version               # 1.14.9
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

The VPC catalog entry is defined. To make it deployable (see
[`docs/soc2-vpc.md`](docs/soc2-vpc.md) for the audit story):

1. **Stand up the reference-architecture prerequisites** — the S3/DynamoDB
   remote-state backend and the `account-map` component (provider assume-role +
   flow-logs bucket lookup) the Cloud Posse VPC component depends on.
2. **Close the default-SG gap** — lock the VPC's default security group to
   deny-all (CIS AWS 5.4) via AWS Config remediation, an SCP, or a small
   dedicated component.
3. **Verify JIT** — `atmos terraform source describe vpc -s core-use1-sandbox`
   and confirm materialized code lands in a git-ignored path.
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
