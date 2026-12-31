# atmos-iac-catalog

An [Atmos](https://atmos.tools) catalog for secure, serverless Kubernetes
(EKS Auto Mode, AKS Automatic, GKE Autopilot) on AWS, Azure and GCP.
[ADR 0001](docs/adr/0001-multi-cloud-secure-kubernetes.md) records its
decisions and the plan that builds it. The catalog holds no live state and
never applies to a real cloud: CI runs on the Floci emulators and mocked
tests only.

Components (`components/terraform/<cloud>/<name>/`) are code written in this
repo against provider resources, with OPA policy for SOC 2 and an optional CIS
Level 1 layer. After `aws/tfstate-backend`, `aws/network` and `aws/eks`,
[install the Auto Mode pools, storage and snapshot controller](components/helmfile/k8s/eks-auto-mode/).
The vendored Cloud Posse components of earlier releases are gone.
`v0.5.0` is the last with them.

Components are **version-governed** and tested on **both Terraform and
OpenTofu**: Terraform 1.17, OpenTofu 1.13 and AWS provider `~> 6.75`, pinned
at the latest stable releases and checked in CI — see
[`docs/versions.md`](docs/versions.md) and
[ADR 0001](docs/adr/0001-multi-cloud-secure-kubernetes.md).

> **Status: actively developed.** Remote state (`aws/tfstate-backend`), the AWS
> network (`aws/network`), the EKS cluster (`aws/eks` and its Auto Mode pools) and the
> policy layer are in place. **Start with the [sandbox](docs/sandbox.md)**. **Pin to the
> latest tag** ([Releases](https://github.com/thejrose1984/atmos-iac-catalog/releases)
> · [CHANGELOG](CHANGELOG.md)).

## Layout

```
.
├── atmos.yaml                       # Atmos config for developing/validating THIS catalog
├── .atmos.d/commands.yaml           # `atmos catalog <task>`: validate, lint, policy, matrix, test, smoke, eks-isolated, scan, drift
├── components/
│   ├── helmfile/k8s/eks-auto-mode/  # compute, network policy and storage
│   └── terraform/
│       ├── aws/tfstate-backend/     # S3 remote state, native locking, customer-managed KMS key
│       ├── aws/network/             # private VPC: NAT per zone, endpoints, flow logs (D11)
│       ├── aws/eks/                 # private EKS Auto Mode cluster
│       ├── aws/eks-snapshot-controller/ # managed EKS add-on after the pools
│       └── test/                    # D17 test fixtures (committed): write-only, plain-secret; cluster-interface (D3, the shared cluster inputs)
├── stacks/
│   ├── catalog/                     # Curated config (default vars) per component
│   │   ├── aws/                     # the AWS components' entries
│   │   ├── k8s/baseline.yaml        # shared cluster defaults (D3)
│   │   └── emulator/                # Floci emulators (atmos emulator), images pinned by digest
│   ├── mixins/                      # YAML Atmos mixins (stack imports): policy, compliance/{soc2,cis-level1}
│   ├── schemas/opa/{stack,plan,ci}/ # the OPA policy (Rego) and its tests
│   └── deploy/                      # Deployable stacks (validated in CI)
│       ├── sandbox.yaml             # start here: remote state and a network in one account
│       ├── aws/floci.yaml           # CI: bootstrap aws/tfstate-backend on Floci, then apply the other AWS components (ci-use1-floci)
│       └── test.yaml                # CI: the offline test fixtures (ci-use1-test)
├── compliance/                      # controls.yaml (SOC 2 control catalog), exceptions.yaml (accepted gaps, each expiring), cis/schema.json (CIS mapping format)
├── scripts/                         # version lint, workflow rule, scans and drift checks (run by atmos catalog)
├── .tool-versions                   # every CLI pinned: terraform 1.17.3, opentofu 1.13.12, tflint, opa, trivy, …
├── examples/consumer/vendor.yaml    # how your repo vendors components from this catalog
├── docs/                            # bootstrap.md, sandbox.md, versions.md, vendoring.md, floci-local.md, disaster-recovery.md, cis-level1.md, networking.md, monitoring-and-evidence.md, supply-chain.md, policy-and-tenancy.md, compliance.md (generated), ci-emulators.md
├── .github/actions/setup-atmos/     # atmos from the official image, pinned by digest
└── .github/workflows/              # validate, scan, upstream-drift, release-please, ai
```

> A component's entry is `stacks/catalog/<cloud>/<name>.yaml`; the clusters' are in
> `stacks/catalog/k8s/`.

## Start with remote state

Every other component keeps its state in the backend, so it comes first:
`aws/tfstate-backend`, then `aws/network`, then `aws/eks`.
[`docs/bootstrap.md`](docs/bootstrap.md) has the cold-start procedure.

The catalog deploys into accounts you already have. It doesn't manage AWS
Organizations ([ADR 0002](docs/adr/0002-retire-organization-tier.md)).

## Using the components

Fork this repo, or vendor components by tag into your own
(`components/terraform/<cloud>/<name>?ref=vX.Y.Z`; ADR 0001, D1). See
[`docs/vendoring.md`](docs/vendoring.md).

## Next steps

ADR 0001's [implementation plan](docs/adr/0001-multi-cloud-secure-kubernetes.md#implementation-plan-one-pr-each)
lists them in order. Isolated emulator tests come next, followed by GCP
and Azure.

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
atmos catalog validate   # stacks, workflows (actionlint), committed HCL formatting, offline
atmos catalog lint       # version-policy and interface lints, OPA policy and its tests, offline
atmos catalog test       # mocked component tests and fixtures on both engines, plan policy, offline
atmos catalog smoke      # start Floci, bootstrap aws/tfstate-backend, apply the other components, stop it
atmos catalog scan       # Trivy: pinned images and the components' HCL
atmos catalog zizmor     # advisory offline scan of .github
atmos catalog drift      # report whether any pin is behind latest

# Single-account plan against your own AWS account (see docs/sandbox.md):
atmos terraform plan aws/network -s plat-use1-sandbox

# Pick the engine per command:
ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos catalog test
```

CI runs the same commands, and each writes its results to the GitHub job
summary: `validate` (validate, lint, and test + smoke on both engines and on
Atmos's `use` and floor) on every PR,
`scan`, and the weekly `upstream-drift` check.
See the [workflow security review guide](docs/workflow-security.md) for the
advisory zizmor baseline and when to request a focused review.

The [isolated EKS job](docs/ci-emulators.md#isolated-eks-on-floci) runs
separately on both engines. It needs a disposable GitHub-hosted runner
because it mounts the Docker socket and changes the runner firewall.
Local smoke tests use Floci's socket-free EKS mock.

## License

[Apache-2.0](LICENSE).
