# atmos-iac-catalog

An [Atmos](https://atmos.tools) catalog for secure, serverless Kubernetes
(EKS Auto Mode, AKS Automatic, GKE Autopilot) on AWS, Azure and GCP.
[ADR 0001](docs/adr/0001-multi-cloud-secure-kubernetes.md) records its
decisions and the plan that builds it. The catalog holds no live state and
never applies to a real cloud: CI runs on the Floci emulators and mocked
tests only.

It's mid-migration (ADR 0001, D2). **Catalog-owned components**
(`components/terraform/<cloud>/<name>/`) are code written in this repo against
provider resources, with OPA policy for SOC 2 and an optional CIS Level 1
layer. `aws/tfstate-backend` and `aws/network` are in place; the cluster and
Kubernetes components follow. **Legacy components** (Cloud Posse modules)
are vendored [just in time](docs/vendoring.md) into git-ignored files, frozen
at their current tags until they're replaced or retired.

Components are **version-governed** and tested on **both Terraform and
OpenTofu**: Terraform 1.17, OpenTofu 1.13 and AWS provider `~> 6.75`, pinned
at the latest stable releases and checked in CI — see
[`docs/versions.md`](docs/versions.md) and
[ADR 0001](docs/adr/0001-multi-cloud-secure-kubernetes.md).

> **Status: actively developed.** Remote state (`aws/tfstate-backend`), the AWS
> network (`aws/network`) and the policy layer are in place; the EKS components
> are next (ADR 0001's implementation plan). The legacy foundational layer and a
> single-account **[sandbox on-ramp](docs/sandbox.md)** still work. **Pin to the
> latest tag** ([Releases](https://github.com/thejrose1984/atmos-iac-catalog/releases)
> · [CHANGELOG](CHANGELOG.md)).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── .atmos.d/commands.yaml           # `atmos catalog <task>`: vendor, validate, lint, policy, matrix, test, smoke, govcheck, scan, drift
├── components/
│   └── terraform/
│       ├── aws/tfstate-backend/     # catalog-owned (ADR D2): S3 remote state, native locking, customer-managed KMS key
│                                    # legacy components below: only component.yaml committed, code vendored at runtime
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
│   │   ├── aws/                     # catalog-owned AWS components' entries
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
│       ├── aws/floci.yaml           # CI: bootstrap aws/tfstate-backend on Floci, then plan the legacy components (ci-use1-floci)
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

> A catalog-owned component's entry is `stacks/catalog/<cloud>/<name>.yaml`. A
> legacy component's is `stacks/catalog/<name>/`, and its
> `components/terraform/<name>/` holds only the `component.yaml` manifest in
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

## How vendoring works here (legacy components)

Each legacy component ships a pinned `component.yaml` (source repo + version).
`atmos catalog vendor` runs `atmos vendor pull` to fetch the upstream Terraform
into a git-ignored directory and checks it against `vendor.lock.yaml`; on every
terraform command Atmos writes the version policy in as override files —
nothing vendored is committed. Adopters take the catalog-owned components
either by forking this repo or by vendoring them by tag
(`components/terraform/<cloud>/<name>?ref=vX.Y.Z`; ADR 0001, D1). See [`docs/vendoring.md`](docs/vendoring.md) and
[`docs/versions.md`](docs/versions.md).

## Next steps

ADR 0001's [implementation plan](docs/adr/0001-multi-cloud-secure-kubernetes.md#implementation-plan-one-pr-each)
lists them in order. Next: `aws/eks`'s per-namespace access and secrets
identities, its `k8s/eks-auto-mode` settings, then GCP and Azure.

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
atmos catalog lint       # version-policy and interface lints, OPA policy and its tests, offline
atmos catalog test       # mocked component tests and fixtures on both engines, plan policy, offline
atmos catalog smoke      # start Floci, bootstrap aws/tfstate-backend, plan the legacy components, stop it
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
