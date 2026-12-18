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
├── .atmos.d/commands.yaml           # `atmos catalog <task>`: vendor, validate, lint, policy, matrix, test, smoke, govcheck, scan, drift
├── components/
│   └── terraform/                   # legacy: JIT target, only component.yaml manifests committed
│       ├── aws/tfstate-backend/     # catalog-owned HCL (ADR D2): remote state, S3 native locking, KMS
│       ├── tfstate-backend/         # legacy Tier 0: remote state (S3+DynamoDB) @ v2.1.1
│       ├── organization/            # Tier 1: AWS Organization @ v0.2.0
│       ├── organizational-unit/     # Tier 1: an OU @ v0.1.0
│       ├── account/                 # Tier 1: a member account @ v2.1.0
│       ├── account-map/             # Tier 1: account/role lookup @ v1.537.2
│       ├── vpc/                     # Tier 3 workload @ v2.3.0
│       ├── vpc-flow-logs-bucket/    # Tier 3 workload @ v1.537.0
│       └── test/                    # D17 test fixtures (committed): write-only, plain-secret; cluster-interface (D3, the shared cluster inputs)
├── stacks/
│   ├── catalog/                     # Curated config (default vars) per component
│   │   ├── versions/legacy.yaml     # legacy version policy Atmos writes in: Terraform ~> 1.17, OpenTofu ~> 1.13, AWS ~> 6.75
│   │   ├── providers/               # single-account provider (no role assumption) Atmos writes in
│   │   ├── k8s/baseline.yaml        # shared cluster defaults (D3)
│   │   └── emulator/                # Floci emulators (atmos emulator), images pinned by digest
│   ├── mixins/                      # YAML Atmos mixins (stack imports): policy, compliance/{soc2,cis-level1}
│   ├── schemas/opa/{stack,plan,ci}/ # the OPA policy (Rego) and its tests
│   └── deploy/                      # Deployable stacks (validated in CI)
│       ├── sandbox.yaml             # single-account on-ramp (start here)
│       ├── foundation.yaml          # Tier 0 + Tier 1 multi-account foundation
│       ├── example.yaml             # org-coupled vpc workload reference
│       ├── aws/floci.yaml           # CI: legacy components planned against Floci (ci-use1-floci)
│       └── test.yaml                # CI: the offline test fixtures (ci-use1-test)
├── compliance/                      # controls.yaml (SOC 2 control catalog), exceptions.yaml (accepted gaps, each expiring), cis/schema.json (CIS mapping format)
├── scripts/                         # version lint, workflow rule, scans, override-merge and drift checks (run by atmos catalog)
├── vendor.lock.yaml                 # receipt of every vendored file (atmos vendor verify)
├── .tool-versions                   # every CLI pinned: terraform 1.17.3, opentofu 1.13.12, tflint, opa, trivy, …
├── examples/consumer/vendor.yaml    # How a downstream repo vendors from this catalog
├── docs/                            # bootstrap.md, sandbox.md, versions.md, vendoring.md, soc2-vpc.md, floci-local.md, disaster-recovery.md, cis-level1.md, networking.md, monitoring-and-evidence.md, supply-chain.md, policy-and-tenancy.md, compliance.md (generated), ci-emulators.md
├── .github/actions/setup-atmos/     # atmos from the official image, pinned by digest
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
| **0 — Remote state** | `aws/tfstate-backend` ✅ (legacy: `tfstate-backend`) | **everyone** — the state backend all else depends on |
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

Each component ships a pinned `component.yaml` (source repo + version).
`atmos catalog vendor` runs `atmos vendor pull` to fetch the upstream Terraform
into a git-ignored directory and checks it against `vendor.lock.yaml`; on every
terraform command Atmos writes the version policy in as override files —
nothing vendored is committed. Downstream projects vendor the curated **catalog YAML** from here and
run the same flow. See [`docs/vendoring.md`](docs/vendoring.md) and
[`docs/versions.md`](docs/versions.md).

## Next steps

1. **Set each stack's `backend_type` and `backend`** after bootstrapping
   ([`docs/bootstrap.md`](docs/bootstrap.md)) so every component uses remote state.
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

Everything runs through Atmos, which installs every tool it needs at the
version pinned in `.tool-versions`. `atmos catalog --help` lists the tasks:

```bash
atmos catalog vendor     # JIT-vendor every legacy component, verify against vendor.lock.yaml
atmos catalog validate   # stacks, workflows (actionlint), committed HCL formatting, offline
atmos catalog lint       # version-policy lint and its tests, OPA tests, workflow rule, offline
atmos catalog test       # the mocked D17 fixture: atmos terraform test + lint, offline
atmos catalog smoke      # start Floci, plan the legacy components against it, stop it
atmos catalog govcheck   # EXECUTE the override merge on both engines
atmos catalog scan       # Trivy: pinned images and catalog-owned HCL
atmos catalog drift      # report whether any pin is behind latest

# Single-account plan against your own AWS account (see docs/sandbox.md):
atmos catalog vendor vpc-flow-logs-bucket
atmos terraform plan vpc-flow-logs-bucket -s plat-use1-sandbox

# Pick the engine per command:
ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos catalog test
```

CI runs the same commands, and each writes its results to the GitHub job
summary: `validate` (validate, lint, and test + smoke on both engines and on
Atmos's `use` and floor) on every PR, `governance` (the override merge),
`scan`, and the weekly `upstream-drift` check.

## License

[Apache-2.0](LICENSE). Vendored upstream components keep their own licenses.
