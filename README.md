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

> **Status: v0.1.0 released.** The catalog model and the foundational layer are
> in place — Tier 0 remote state plus opt-in Tier 1 org components — so projects
> can start at **any scale**. The **vpc** entry is shelved (kept, deprioritized).
> Pin to `v0.1.0`; see [CHANGELOG](CHANGELOG.md),
> [Foundational layer](#foundational-layer-start-here), and [`docs/bootstrap.md`](docs/bootstrap.md).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── components/
│   └── terraform/                   # JIT target — only component.yaml manifests committed
│       ├── tfstate-backend/component.yaml   # Tier 0: remote state (S3+DynamoDB) @ v2.1.1
│       ├── vpc/component.yaml                # workload (shelved) @ v2.3.0
│       └── vpc-flow-logs-bucket/component.yaml   # (shelved)
├── overlays/                        # HCL files copied into vendored components
│   ├── catalog-versions.tf          # version overlay: Terraform ~> 1.14, AWS ~> 5.0
│   └── floci-provider.tf            # local-dev: point a component at Floci (make floci-plan)
├── mixins/                          # reserved for YAML Atmos mixins (stack imports)
├── stacks/
│   ├── catalog/                     # Curated config (default vars) per component
│   │   ├── tfstate-backend/
│   │   ├── vpc/                       # (shelved)
│   │   └── vpc-flow-logs-bucket/      # (shelved)
│   └── deploy/example.yaml          # Non-prod example (vpc — shelved)
├── scripts/check-versions.sh        # deterministic version-policy lint
├── Makefile                         # `make vendor` / `make lint` / `make validate`
├── .tool-versions                   # toolchain pin: terraform 1.14.9, opentofu 1.12.3
├── examples/consumer/vendor.yaml    # How a downstream repo vendors from this catalog
├── docs/                            # bootstrap.md, versions.md, vendoring.md, soc2-vpc.md, floci-local.md
└── .github/workflows/validate.yml   # fmt + atmos validate stacks + version-policy lint
```

> Each `stacks/catalog/<name>/` entry mirrors a `components/terraform/<name>/`
> target, but under JIT the latter holds only the `component.yaml` manifest in
> git; the code is vendored at runtime.

## Foundational layer (start here)

A catalog for starting projects *at any scale* is only as good as its bootstrap
layer. It is **layered**: a lean single-account project takes only Tier 0; a
multi-account org opts into Tiers 1–2 on top.

| Tier | Components | Needed by |
|---|---|---|
| **0 — Remote state** | `tfstate-backend` ✅ | **everyone** — the S3/DynamoDB state backend all else depends on |
| 1 — Org / accounts | `organization` ✅, `organizational-unit` ✅, `account` ✅, `account-map` ✅, `account-settings` ⬜ | multi-account orgs only |
| 2 — Access | `aws-teams`, `aws-team-roles`, `iam-role` | cross-account role-based access |
| 3 — Workloads | `vpc` (shelved), … | actual infrastructure |

Deploy in dependency order:
`tfstate-backend → organization → organizational-unit → account → account-map`.
In the next-gen single-resource model the Org and OUs are separate components
(`organization`, `organizational-unit`) — scaffold those to complete a full org.
Lean single-account projects skip Tier 1 entirely. See
[`docs/bootstrap.md`](docs/bootstrap.md) for the cold-start procedure.

## How vendoring works here

Each component ships a pinned `component.yaml` (source repo + version). `make
vendor` runs `atmos vendor pull` to fetch the upstream Terraform into a
git-ignored directory and overlays the version constraints — nothing is
committed. Downstream projects vendor the curated **catalog YAML** from here and
run the same flow. See [`docs/vendoring.md`](docs/vendoring.md) and
[`docs/versions.md`](docs/versions.md).

## Next steps

1. **Wire the backend into `atmos.yaml`** after bootstrapping (uncomment the S3
   `backend` block) so every component uses remote state.
2. **Tier 2 access** — `aws-teams` / `aws-team-roles` for cross-account roles.
3. **`account-settings`** — per-account baseline (password policy, EBS encryption).

## Versioning

Consumers pin to **git tags** (`vMAJOR.MINOR.PATCH`); a component's variables and
outputs are its public contract. Releases are **automated** with
[release-please](.github/workflows/release-please.yml): conventional-commit merges
to `main` accumulate into a Release PR, and merging it tags the version, updates
[CHANGELOG.md](CHANGELOG.md), and publishes the GitHub Release. See
[CONTRIBUTING.md](CONTRIBUTING.md) for the commit convention.

## Local development

```bash
make vendor     # JIT-vendor every component + apply the version overlay
make lint       # version-policy lint (Terraform 1.14.x + AWS provider v5)
make validate   # atmos validate stacks
```

CI runs `atmos validate stacks` and the version-policy lint on Terraform 1.14.9.
