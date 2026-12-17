# atmos-iac-catalog

A **vendorable, JIT-first catalog** for [Atmos](https://atmos.tools). This
repository is a *source* of curated configuration — it holds no live state, and
crucially **no committed Terraform code**. Component code is vendored
[just-in-time](docs/vendoring.md): fetched on demand from canonical upstream
sources at `plan`/`apply` (or in CI) and materialized into a git-ignored
location. What this repo ships is *stack-catalog config* — per component, a
`source` declaration (where the code comes from, pinned by version) plus curated
default variables.

Components are **version-governed** and tested on **both Terraform and
OpenTofu**: Terraform 1.17, OpenTofu 1.13 and AWS provider `~> 6.75`, pinned
at the latest stable releases and checked in CI — see
[`docs/versions.md`](docs/versions.md) and
[ADR 0001](docs/adr/0001-multi-cloud-secure-kubernetes.md).

> **Status: actively developed (current release `v0.4.0`).** The catalog model
> and the foundational layer are in place — Tier 0 remote state plus opt-in Tier 1
> org components — and a single-account **[sandbox on-ramp](docs/sandbox.md)** lets
> you deploy into one AWS account with no Organization or role assumption. **Pin to
> the latest tag** ([Releases](https://github.com/thejrose1984/atmos-iac-catalog/releases)
> · [CHANGELOG](CHANGELOG.md)). Start at the
> [sandbox quickstart](docs/sandbox.md) (single account) or the
> [Foundational layer](#foundational-layer-start-here) (multi-account org).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── components/
│   └── terraform/                   # JIT target — only component.yaml manifests committed
│       ├── tfstate-backend/         # Tier 0: remote state (S3+DynamoDB) @ v2.1.1
│       ├── organization/            # Tier 1: AWS Organization @ v0.2.0
│       ├── organizational-unit/     # Tier 1: an OU @ v0.1.0
│       ├── account/                 # Tier 1: a member account @ v2.1.0
│       ├── account-map/             # Tier 1: account/role lookup @ v1.537.2
│       ├── vpc/                     # Tier 3 workload @ v2.3.0
│       └── vpc-flow-logs-bucket/    # Tier 3 workload @ v1.537.0
├── overlays/                        # HCL files copied into vendored components
│   ├── catalog-versions.tf          # legacy version overlay: Terraform ~> 1.17, AWS ~> 6.75
│   ├── opentofu.tofu                # legacy OpenTofu pin: ~> 1.13
│   ├── sandbox-provider.tf          # single-account provider, no role assumption (make sandbox-plan)
│   └── floci-provider.tf            # local-dev: point a component at Floci (make floci-plan)
├── stacks/
│   ├── catalog/                     # Curated config (default vars) per component
│   │   └── emulator/                # Floci emulators (atmos emulator), images pinned by digest
│   ├── mixins/                      # YAML Atmos mixins (stack imports)
│   ├── schemas/opa/ci/              # the workflow rule (Rego) and its tests
│   └── deploy/                      # Deployable stacks (validated in CI)
│       ├── sandbox.yaml             # single-account on-ramp (start here)
│       ├── foundation.yaml          # Tier 0 + Tier 1 multi-account foundation
│       └── example.yaml             # org-coupled vpc workload reference
├── compliance/exceptions.yaml       # accepted gaps, each with an owner and an expiry
├── tests/engines/write-only/        # mocked D17 test run on both engines
├── scripts/                         # version lint, workflow rule, scans, override-merge and drift checks
├── Makefile                         # make vendor / lint / policy / scan / govcheck / drift / validate / sandbox-plan
├── .tool-versions                   # every CLI pinned: terraform 1.17.3, opentofu 1.13.11, tflint, opa, trivy, …
├── examples/consumer/vendor.yaml    # How a downstream repo vendors from this catalog
├── docs/                            # bootstrap.md, sandbox.md, versions.md, vendoring.md, soc2-vpc.md, floci-local.md, disaster-recovery.md, cis-level1.md, networking.md, monitoring-and-evidence.md, supply-chain.md, policy-and-tenancy.md, ci-emulators.md
└── .github/workflows/              # validate, scan, governance, upstream-drift, floci-smoke, release-please, ai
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
| 3 — Workloads | `vpc` ✅, `vpc-flow-logs-bucket` ✅, … | actual infrastructure (see the [sandbox quickstart](docs/sandbox.md)) |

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
[release-please](.github/workflows/release-please.yml), weekly on Wednesday
evenings (US Eastern): conventional-commit merges to `main` accumulate into a
Release PR, and once it is merged the next run tags the version, updates
[CHANGELOG.md](CHANGELOG.md), and publishes the GitHub Release. See
[CONTRIBUTING.md](CONTRIBUTING.md) for the commit convention.

## Local development

```bash
make vendor       # JIT-vendor every component + apply the version overlay
make lint         # version-policy lint and its tests, offline
make validate     # atmos validate stacks
make govcheck     # EXECUTE the override merge on both engines
make drift        # report whether any upstream component pin is behind latest
make sandbox-plan # single-account plan against your own AWS account (see docs/sandbox.md)
```

CI runs the offline `validate` (fmt + `atmos validate stacks` + version lint) on
every PR, the `governance` workflow that executes the version override merge, and
a weekly `upstream-drift` check.

## License

[Apache-2.0](LICENSE). Vendored upstream components keep their own licenses.
