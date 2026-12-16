# ADR 0001: Multi-cloud secure Kubernetes on catalog-owned IaC, Atmos-driven, with OPA-enforced SOC 2 controls and optional CIS Level 1

- **Status:** Proposed
- **Date:** 2026-12-14 (updated 2026-12-15)
- **Deciders:** @thejrose1984
- **Supersedes:** the README's "no committed Terraform" model for new
  components, and its note that the OpenTofu CI leg was dropped

## Context

The catalog today is an AWS-only, JIT-vendored Atmos catalog. It ships stack
configuration and `component.yaml` manifests pointing at upstream (mostly
Cloud Posse) components, never Terraform code. It covers remote state, the AWS
Organization tiers and a SOC 2-oriented VPC.

We want it to be an internal developer platform (IDP) that can deploy a
**secure Kubernetes cluster on AWS (EKS), Azure (AKS) and GCP (GKE)**. "Can"
matters: the catalog supports all three, but each team that adopts it, by
forking or by vendoring, decides which clouds it actually deploys to. The
requirements are:

1. **Atmos-driven and DRY.** Shared intent is declared once.
2. **Catalog-owned IaC.** The catalog ships its own Terraform/OpenTofu
   components rather than vendoring third-party ones (see the findings below).
3. **OPA enforces the catalog's SOC 2 controls** for a given cluster. The
   cluster can also be configured to meet **CIS Level 1** of the CIS Amazon
   EKS, Azure Kubernetes Service (AKS) and Google Kubernetes Engine (GKE)
   Benchmarks, which an adopter turns on and maps (D13). Neither makes a
   cluster "compliant" by itself: SOC 2 is an audit of the adopter's
   organization, and CIS conformance is shown with the adopter's own scan
   results.
4. **Engine-neutral.** Everything works on **both Terraform and OpenTofu**, and
   CI tests that.
5. **Providers and engines pinned at their latest stable release.**
6. **CI/CD runs only against cloud emulators** (the Floci family: Floci for
   AWS, floci-az, floci-gcp), never against live cloud accounts.
7. **Dependabot raises remediation PRs automatically**, and every one still
   needs a person's approval before it merges.
8. **Adopters choose their clouds and how they adopt.** A team can fork the
   repo or vendor its tagged components, and can deploy to one, two or all
   three clouds. Nothing assumes all three.
9. **HA and recoverable backups are part of the cluster design.**
   Networking and clusters survive the loss of a zone by default. Backups
   are protected, survive the loss of their region, and restore into a new
   cluster in any region of the same cloud, a procedure that is tested.
   Automated regional failover, recovery targets and DNS failover are built
   in forks (D1, D12).
10. **Serverless clusters.** The cloud runs, scales and patches the compute;
    nobody using the catalog creates, sizes or patches nodes. Clusters that
    need customer-managed nodes are built in forks (D1), not in the
    catalog.
11. **No public interfaces.** Nothing the catalog creates accepts inbound
    connections from the internet: not the cluster API, not workloads, not
    storage. Anything public is built outside the catalog's clusters (D14).

### Findings that shape this decision (checked 2026-12-14)

The first draft of this ADR kept the vendoring model. Investigating it turned up
the problems that led to requirement 2.

**Upstream components carry decisions we don't control:**

- **Architecture.** Cloud Posse components assume their reference
  architecture. The provider assumes a role looked up from `account-map`
  remote state, the VPC reads the flow-logs bucket through remote state, and
  naming goes through `null-label`. None of this exists on Azure or GCP, and
  it's why the sandbox on-ramp needs a provider-swap overlay.
- **Provider versions.** The latest `aws-eks-cluster` (v1.543.1) requires AWS
  provider `>= 6.42.0`. Meanwhile `account`, `organization`,
  `organizational-unit` and `vpc-flow-logs-bucket` still declare `< 6.0.0` at
  their latest releases. We found the caps are stale: with the constraint
  overridden to `~> 6.75`, all seven current components initialize on AWS 6.75.0
  under both engines
  ([evidence](0001-evidence.md#upstream-components-and-both-engines-2026-12-14)).
  But each upgrade means overriding someone else's metadata.
- **Resource shape.** The Azure Verified Module for AKS (0.9.0, released
  2026-12-10) is pre-1.0 and uses only `azapi`. Its plan is a generic `body`
  object, which makes plan-time policy brittle.
- **Hidden gaps.** The CIS "default security group denies all" control isn't
  handled by the vendored VPC (`docs/soc2-vpc.md`, gap 1).
- **Our own vendoring bug.** `account-map` fails `validate` on every engine and
  provider version, because `included_paths: "**/*.tf"` drops the
  `account-info.tftmpl` template its outputs read. This bug is ours, not
  upstream's, but it shows that vendored code we never read or test fails
  quietly.

**OpenTofu behavior:** OpenTofu 1.12.3 (the toolchain pin) and 1.13.9 **ignore
`required_version` in `.tf` files** and enforce it only from `.tofu` files. When
`x.tf` and `x.tofu` both exist, OpenTofu loads only `x.tofu`, and Terraform
ignores `.tofu` files entirely. So `required_providers` can live once in a `.tf`
file that both engines read, while each engine's version pin lives where only
that engine enforces it (D4). Both engines were checked
([evidence](0001-evidence.md#upstream-components-and-both-engines-2026-12-14)).
Today's overlay pins nothing for OpenTofu.

**Testing works on both engines:** one `.tftest.hcl` file using
`mock_provider` passes unchanged under Terraform 1.14.9 and OpenTofu 1.12.3.

**Registries:** every provider we need is on both the Terraform and OpenTofu
registries. Latest stable on 2026-12-14: `hashicorp/aws` 6.75.0,
`hashicorp/azurerm` 5.16.0, `hashicorp/google` and `google-beta` 8.12.0.

**CIS benchmarks (checked 2026-12-15):**

- CIS's site lists the EKS, AKS and GKE Benchmarks at **2.1.0**. EKS Auto
  Mode, AKS Automatic and GKE Autopilot have benchmarks of their own.
- The benchmark documents need a free CIS account, and their item text isn't
  published elsewhere. kube-bench (v0.17.0, released 2026-11-30), the common
  open-source scanner, supports at most CIS EKS 1.8.0, AKS 1.8 and GKE 1.9.0.
- The three benchmarks share one structure: control plane logging, worker
  node (kubelet) configuration, Kubernetes policies (RBAC and service
  accounts, Pod Security, network policies, secrets, namespaces), and the
  cloud's managed services (registries and image scanning, cloud identity,
  secrets encryption, cluster networking, authentication). Item numbers
  differ per cloud and per version.
- The cloud provider manages the control plane, and on GKE the node OS, so
  their items can't be configured or scanned by the customer (Google's CIS
  page). GKE enables the unauthenticated kubelet read-only port by default.
- Level 1 is narrower than this catalog's defaults. In the GKE 2.0.0
  benchmark (Tenable's published Level 1 and Level 2 audit files), network
  policy enforcement, Pod Security baseline or stricter, the RBAC items,
  release channels, Shielded Nodes with integrity monitoring,
  Container-Optimized OS, private nodes, VPC-native networking, logging and
  disabling client certificates and ABAC are Level 1. Default-deny network
  policies, Cloud KMS secrets encryption, a private or DNS-based control
  plane endpoint, authorized networks, Workload Identity, the GKE metadata
  server, Secure Boot and node auto-upgrade are Level 2.

**Serverless cluster modes (checked 2026-12-15):**

- **Per-pod compute can't carry the controls this ADR needs.**
  - EKS on Fargate: no DaemonSets, no privileged containers, and the VPC
    CNI's network policies "can't [be applied] to Fargate"; EKS Pod
    Identity isn't supported there (AWS EKS documentation). AWS now calls
    EKS Auto Mode "the recommended approach moving forward" over Fargate.
  - AKS virtual nodes (Azure Container Instances): no Kubernetes network
    policies, persistent volumes, DaemonSets or managed identities, and the
    cluster still needs a regular node pool (Microsoft's virtual nodes
    documentation).
- **Platform-managed modes can.** EKS Auto Mode, AKS Automatic and GKE
  Autopilot each create, scale, patch and repair the nodes, and customers
  can't log in to or change them. All three enforce Kubernetes network
  policies (Auto Mode's network policy controller, Azure CNI Overlay with
  Cilium, Dataplane V2) and support workload identity.
- **Each restricts what pods may do.** GKE Autopilot rejects privileged
  containers and write-mode `hostPath` volumes unless the workload matches
  an allowlist: a partner's, or a customer-owned one that an organization
  administrator approves through an organization policy. AKS Automatic
  turns on Azure Policy deployment safeguards and baseline Pod Security in
  enforce mode, through the Azure Policy add-on, which runs its own
  Gatekeeper.
- **Terraform:** `aws_eks_cluster` takes Auto Mode's `compute_config` and
  `google_container_cluster` takes `enable_autopilot`. azurerm 5.16.0 has no
  AKS Automatic SKU, and `azurerm_kubernetes_cluster` still requires a
  system `default_node_pool`; its node autoprovisioning covers user nodes
  only.
- **Emulators:** all three accept these modes' settings but run a plain k3s
  cluster, so none of the platforms' admission restrictions apply in CI
  ([evidence](0001-evidence.md#serverless-modes-on-the-emulators-2026-12-15)).

**Emulators:** Floci (AWS), floci-az and floci-gcp back EKS, AKS and GKE with
real k3s clusters in Docker. CI can therefore plan and apply clusters, and run
in-cluster policy checks, without cloud credentials. Coverage still has gaps
per API.

**Prior art:** a pattern already proven in another Atmos project runs OPA at
the stack layer (Atmos `settings.validation`) and the plan layer (OPA on
`show -json`). It also keeps a control catalog that every Rego rule cites, and
exceptions that expire. This ADR adopts that pattern.

## Decision drivers

- No architectural decisions inherited from code we don't own.
- One statement of cluster security intent, not three hand-maintained copies.
- Evidence an auditor can follow from a SOC 2 criterion to the code and the
  rule enforcing it.
- Secure by default without a CIS account: every setting a CIS Level 1
  profile needs exists as a component input, so an adopter can turn CIS on
  without editing catalog code.
- No live cloud accounts, credentials or cloud cost anywhere in CI/CD.
- Adopters can fork or vendor, deploy to any subset of the three clouds, and
  take later releases without fighting merge conflicts.
- Both engines work, proven on every PR.
- No public interfaces: nothing the catalog creates can be reached from the
  internet.
- No single zone failure takes down a cluster, and restoring a cluster from
  its backups, in any region, is planned and tested, not improvised.

## Decision

### D1. A catalog that ships its own code, adopted by fork or vendor

The catalog itself never applies to real clouds. Its deploy stacks are
**validated examples** (`stacks/deploy/examples/`). "Deploy a secure cluster"
means an adopter imports one `stacks/catalog/k8s/<cloud>` entry plus a
compliance mixin and gets a cluster with that profile's controls. There are two
supported ways to adopt it:

| | Vendor | Fork |
|---|---|---|
| How | `atmos vendor pull` of this repo's components by tag (`github.com/thejrose1984/atmos-iac-catalog//components/terraform/<cloud>/<name>?ref=vX.Y.Z`) into the adopter's own repo | a GitHub fork (or a clone) of the whole repo |
| Adopter's stacks live in | their own repo | `stacks/deploy/<adopter>/`, beside the examples |
| Taking a new release | bump `ref` | merge the upstream release tag |
| Gets | components only; brings its own stacks, policies and CI | everything: components, catalog stacks, policies, CI |

**Upstream-owned and adopter-owned paths.** So that a fork can merge each
release without conflicts, the catalog owns `components/`, `stacks/catalog/`,
`stacks/mixins/`, `stacks/schemas/`, `stacks/deploy/examples/`,
`compliance/controls.yaml` and its own workflows. Adopters put their changes in
paths the catalog never writes to: `stacks/deploy/<adopter>/`,
`compliance/exceptions.d/<adopter>.yaml`, `compliance/cis.d/<adopter>/`
(their CIS mapping, D13), and workflows of their own. A fork
that edits upstream-owned files can, but then owns the conflicts. A CI lint in
the catalog checks that no release writes to adopter-owned paths.

**Customer-managed nodes belong in forks.** The catalog's clusters are
serverless (requirement 10). A fork that needs managed node groups or
node pools adds its own components in a folder the catalog never writes to
(`components/terraform/<adopter>/`), with its own stacks. On EKS a node group
can sit beside Auto Mode in the same cluster, using the outputs `aws/eks`
already exposes (cluster name, OIDC issuer, subnets). On AKS and GKE the
cluster mode is fixed at creation, so a fork that needs nodes writes its own
AKS Standard or GKE Standard cluster component instead.

**Regional failover belongs in forks too.** A warm standby cluster, DNS
failover and the adopter's RTO and RPO targets depend on its applications,
their data replication, its network edge and its business, none of which a
cluster catalog can decide. A fork builds them in its own paths on top of
what the catalog ships: the same stack applied with another `environment`,
backups replicated out of region, and the restore runbooks (D12).
[`docs/disaster-recovery.md`](../disaster-recovery.md#building-regional-failover-in-a-fork)
records the per-cloud facts a fork starts from.

**Cloud choice is by import, not by flag.** An adopter deploys to a cloud by
importing that cloud's catalog entries in its deploy stacks. A cloud it never
imports costs it nothing: each cloud's components live in their own folders,
so their providers are never downloaded, and a fork doesn't have to delete the
other clouds' code. Shared pieces (the D3 interface, the Gatekeeper library,
the control catalog) don't assume any particular cloud, and the compliance
matrix reports coverage for each cloud an adopter uses.

### D2. Catalog-owned components, built on provider resources

Each component is a root module written in this repo directly against provider
resources:

| Cloud | State | Network | Cluster |
|---|---|---|---|
| AWS | `aws/tfstate-backend` (S3) | `aws/network`: VPC, private subnets per zone, NAT per zone, VPC endpoints, flow logs to an encrypted bucket, default SG locked to deny-all | `aws/eks`: **EKS Auto Mode** cluster (compute, block storage and load balancing), network policy enforcement, KMS secrets encryption, control-plane logs, access entries |
| Azure | `azure/tfstate-backend` (Storage) | `azure/network`: VNet, subnets, zone-redundant StandardV2 NAT gateway, private endpoints, NSG flow logs | `azure/aks`: **AKS Automatic** cluster (custom virtual network, API server virtual network integration), Entra ID with Azure RBAC, local accounts off, OIDC issuer and workload identity, Key Vault KMS, diagnostic logs |
| GCP | `gcp/tfstate-backend` (GCS) | `gcp/network`: VPC, regional subnets with secondary ranges, Cloud NAT, Private Google Access, flow logs | `gcp/gke`: regional **GKE Autopilot** cluster, private nodes, Workload Identity, Cloud KMS database encryption, logging |

Each cloud also gets a `<cloud>/backup-storage` component for cluster backups
(D12). Networking and HA details are in D11 and D12.

**EKS Auto Mode's Kubernetes-side settings are a component too.** Some of
Auto Mode's configuration lives in Kubernetes objects, not in
`aws_eks_cluster`: the NodeClass that chooses the network's private subnets
and security groups and turns on network policy enforcement and its event
logs, the NodePools that use it, and the setting that turns on Auto Mode's
network policy controller. A `k8s/eks-auto-mode` helmfile component creates
them from stack config, and `aws/eks` exposes the outputs they need. The
exact objects are confirmed against AWS's documentation in PR 3. Auto Mode
also has no CSI snapshot controller (AWS's Auto Mode storage guide, checked
2026-12-15), which Velero's data mover needs (D12): `aws/eks` installs the
`snapshot-controller` EKS add-on, which supports Auto Mode, and
`k8s/eks-auto-mode` creates a VolumeSnapshotClass for the Auto Mode
driver, `ebs.csi.eks.amazonaws.com`.

**AKS Automatic is the one resource not written with typed resources.**
azurerm 5.16.0 can't create it (no Automatic SKU, and a required system node
pool), so `azure/aks` creates the managed cluster with `azapi_resource`,
pinned to one `Microsoft.ContainerService/managedClusters` API version, and
uses typed azurerm resources for everything around it (identities, Key
Vault, diagnostic settings, role assignments).

**azapi works on floci-az** under both engines
([evidence](0001-evidence.md#azapi-on-floci-az-2026-12-15)), with two
consequences:

- **A dropped property doesn't show in the plan.** floci-az drops some of
  the cluster's properties
  ([floci-az#990](https://github.com/floci-io/floci-az/issues/990),
  [floci-az#994](https://github.com/floci-io/floci-az/issues/994)), and
  azapi's `ignore_missing_property`, on by default, hides a property the
  service doesn't return. The plan rules read the planned `body`, and the
  Azure leg also reads the cluster back after apply and compares the
  properties floci-az keeps; the dropped ones are exceptions with an
  expiry until floci-az stores them.
- **azapi's emulator settings stay in the emulator stack** (D7): its
  `endpoint` list, `disable_instance_discovery = true`, floci-az's CA and
  the `localhost.floci.io` host name its certificate covers.

The plan rules for that one resource read its `body` at the pinned API
version (D6). When azurerm can
create an AKS Automatic cluster, `azure/aks` moves to it in its own PR. The
alternative, AKS Standard with node autoprovisioning, was rejected: it keeps
a customer-managed system node pool, which requirement 10 rules out.

Rules:

- **No third-party modules by default.** A third-party module (Cloud Posse,
  `terraform-aws-modules`, AVM, `terraform-google-modules`, …) is allowed only
  through its own ADR stating why provider resources aren't enough. It is then
  pinned exactly.
- **Every component is self-contained,** so an adopter can vendor it alone:
  no `../` module paths, no remote-state lookups, no role assumption inside the
  provider block. Credentials come from the environment (Atmos auth or the
  adopter's CI). Inputs from other components are wired in stack config with
  Atmos `!terraform.output`.
- **Secure by default.** The insecure option is never the default, and HCL
  `validation` blocks reject unsafe combinations, such as a backup location
  in the cluster's own region. These guardrails hold even for adopters who
  don't run the OPA policies.
- **Naming and tags come from Atmos.** Components take `name` and `tags`
  inputs. There's no `null-label`, and no naming logic in HCL.
- **Existing vendored components** (`organization`, `organizational-unit`,
  `account`, `account-map`, and the current `vpc` / `vpc-flow-logs-bucket` /
  `tfstate-backend`) become **legacy**. They keep working under the current
  overlay mechanism, with AWS raised to the latest stable major (D5). New
  components never depend on them. ADR 0002 decides whether the Organization
  tier is rewritten or retired.
- **Gatekeeper is not Terraform.** It's installed by an Atmos helmfile
  component from the upstream Helm chart (D6).
- **Remote state is provided but optional.** Each `<cloud>/tfstate-backend`
  component, plus the documented bootstrap (create with local state, then
  migrate into itself), gives an adopter remote state with locking for the
  clouds it uses. Real deployments need remote state: `!terraform.output`
  wiring reads it, and DR depends on it (D12). Which backend a stack uses is
  stack configuration (Atmos `backend_type` and `backend`), not component
  code. An adopter that already has a backend, such as HCP Terraform or an
  existing bucket, points a mixin at it and never deploys the catalog's
  `tfstate-backend`. The SOC 2 profile requires the backend to be remote,
  encrypted and versioned, whoever owns it.

Identity and account structure on Azure (subscriptions) and GCP (projects) is
**out of scope**. Components take subscription and project IDs as inputs.

### D3. DRY model: one interface for all three clusters

Because we own the code, the three cluster components share **one input
interface** for everything that means the same thing on each cloud. The shared
intent then goes straight into `vars`, with no translation layer:

```yaml
# stacks/catalog/k8s/baseline.yaml: shared by EKS, AKS and GKE
components:
  terraform:
    k8s-cluster/defaults:
      metadata:
        type: abstract
      vars:
        kubernetes_version: "<minor>"   # pinned on EKS; starting version on AKS and GKE (D5)
        secrets_encryption: true
        audit_logs: true
        local_accounts: false
        audit_log_retention_days: 365   # D13
        kms_rotation_days: 365          # D13
        disk_encryption_cmk: true       # D13: node disks and volumes
        deletion_protection: true       # D13: cluster and keys
        alert_destination: ""           # D15: SNS topic, action group or notification channel
        threat_detection: ""            # D15: guardduty, defender, scc or another named service
        audit_log_export: ""            # D15: destination outside the cluster's account
        image_signing: {}               # D16: verifiers and trusted keys or certificates
        image_scanning: ""              # D15: inspector, defender, artifact-analysis or another named scanner
        namespaces: {}         # D6, D13: name -> owner group, quota, limits
        break_glass_group: ""  # D13: cluster-admin, alerted on use
        zone_count: 3          # D12
        backup:
          enabled: true        # D12
          schedule: "0 3 * * *"  # D12: daily; with replication lag, sets the RPO
          ttl: 720h            # D12: 30 days; the bucket's lock period equals it
        pull_through_cache:
          enabled: false       # D9
```

```yaml
# stacks/catalog/k8s/eks.yaml: only what is AWS-specific
import:
  - catalog/k8s/baseline
components:
  terraform:
    k8s-cluster:
      metadata:
        component: aws/eks
        inherits: [k8s-cluster/defaults]
      vars:
        subnet_ids: !terraform.output network private_subnet_ids
```

`aks.yaml` and `gke.yaml` look the same, apart from their own cloud-specific
inputs. A CI lint checks that every cluster component declares the shared
inputs with the same names, types and defaults. `<cloud>/backup-storage`
takes `kms_rotation_days` too, under the same rule.

Target layout:

```text
components/terraform/{aws,azure,gcp}/<component>/   # catalog-owned HCL
  versions.tf  opentofu.tofu                        # providers + engine pins (D4)
  tests/*.tftest.hcl                                # mocked-provider tests (D7)
components/terraform/<legacy>/component.yaml        # vendored, legacy (D2)
components/helmfile/k8s/{gatekeeper,velero,namespaces,external-secrets,eks-auto-mode,gateway,ratify,evidence}/  # D2, D6, D12-D16
stacks/catalog/{aws,azure,gcp}/<component>.yaml
stacks/catalog/k8s/{baseline,eks,aks,gke,gatekeeper,velero}.yaml
stacks/mixins/compliance/{soc2,cis-level1}.yaml     # sets settings.compliance; cis-level1 is opt-in (D13)
stacks/mixins/availability/{standard,minimal}.yaml  # D12
stacks/schemas/opa/{stack,plan,ci}/                 # Rego + tests
stacks/deploy/examples/{aws,azure,gcp}/...          # catalog-owned (D1)
stacks/deploy/<adopter>/...                         # adopter-owned (D1)
compliance/controls.yaml  compliance/exceptions.yaml
compliance/cis/schema.json                          # format of a CIS mapping (D13)
compliance/cis.d/<adopter>/<cloud>-<version>.yaml   # adopter-owned CIS mapping (D1, D13)
compliance/k8s-support.yaml                         # D5
compliance/exceptions.d/<adopter>.yaml              # adopter-owned (D1)
```

The empty root `mixins/` moves to `stacks/mixins/`, because stack imports
resolve under `stacks/`.

### D4. Engine-neutral HCL

- **Providers are declared once; engine pins live in separate files.** Each
  component has:
  - `versions.tf`: the only `required_providers` block, read by both engines,
    plus Terraform's `required_version`, which OpenTofu ignores in `.tf`
    files;
  - `opentofu.tofu`: only OpenTofu's `required_version`. It has a different
    base name on purpose, so it doesn't shadow `versions.tf`.

  We verified that both engines install the providers from `versions.tf`, that
  OpenTofu 1.13.9 is rejected by `opentofu.tofu`'s `~> 1.12.0`, and that
  Terraform is rejected by a wrong pin in `versions.tf`. A same-named
  `versions.tofu` was rejected as a design: it would duplicate the provider
  block, and Dependabot (D10) would then bump only one copy.
  `check-versions.sh` asserts both pins match `.tool-versions`.
- **Allowed language features are the intersection of both engines.** No
  Terraform `action` blocks or `.tfquery.hcl` list queries, and no OpenTofu
  state encryption, provider `for_each` or other `.tofu`-only syntax beyond
  the version pair. Adopters may still enable engine-specific features, such
  as OpenTofu state encryption, in their own configuration.
- **Tests use `.tftest.hcl`**, which both engines run.
- **Lock files are not committed.** The two registries produce different
  hashes, and adopters resolve their own. In the azapi check (D2), a lock
  file written by `tofu init` made Terraform refuse to run until it was
  regenerated, so CI gives each engine its own working copy and runs
  `init` there.

### D5. Providers and engines pinned at the latest stable release

- Each provider gets one catalog-wide constraint with its floor at the latest
  stable minor and its ceiling at the next major: `aws ~> 6.75`,
  `azurerm ~> 5.16`, `google`/`google-beta ~> 8.12`. Pre-releases are never
  used.
- In catalog-owned components, the constraint is written directly in
  `versions.tf`. Legacy vendored components keep the override-file mechanism:
  `catalog-versions_override.tf` carries the provider constraint, with stale
  upstream caps overridden, and an `opentofu_override.tofu` adds OpenTofu's
  pin. They must still initialize and validate on both engines.
- Dependabot (D10) raises floors in catalog-owned components. The existing
  `upstream-drift` workflow covers what Dependabot can't see: the engine pins
  in `.tool-versions`, and the legacy override files.
  - Floors are raised routinely.
  - A new major is adopted in its own PR once the D7 checks pass on it.
  - Trailing behind is allowed only through a `compliance/exceptions.yaml`
    entry with an owner and an expiry.
- **The engines follow the same rule.** Terraform and OpenTofu are pinned
  to an exact patch of their latest stable minor in `.tool-versions` (the
  Atmos toolchain accepts only exact versions), and each component's
  `required_version` floors sit at that minor (D4). PR 1 moves the pins from
  Terraform 1.14.9 and OpenTofu 1.12.3 to the then-latest patches: on
  2026-12-15 those were Terraform 1.17.3 and OpenTofu 1.13.11 (each
  project's GitHub releases). Terraform had published no 1.14 release since
  1.14.9 in April, and OpenTofu 1.12.3 was ten patches behind its own minor.
  - Patch releases arrive through `upstream-drift` (below) and are bumped
    routinely.
  - A new minor is adopted in its own PR once the D7 checks pass on both
    engines; D4's rule that components use only HCL both engines support
    is what keeps the two engines' minors independent.
  - Trailing behind is allowed only through an exception with an owner and
    an expiry, as for providers.
- **Every tool is pinned, not only the engines.** `.tool-versions` holds an
  exact version of each CLI that the Make targets and CI run: Terraform,
  OpenTofu, helmfile, Helm, kubectl, OPA, tflint, Trivy, the Velero CLI,
  `promtool`, `cosign` and `notation`.
  The Atmos toolchain installs them from the Aqua registry, so local runs
  and CI use the same binaries. PR 1 confirms each is in that registry; one
  that isn't is installed in CI by a pinned, checksum-verified download, as
  an exception with an expiry. Dependabot has no ecosystem for
  `.tool-versions` (GitHub's supported-ecosystems list, checked
  2026-12-15), so `upstream-drift` watches every entry, as it already does
  for the engines, and opens an issue when one falls behind; a maintainer
  raises the bump PR, which runs the full D7 checks.
- **Atmos itself has a floor.** `atmos.yaml`'s `version` constraint is the
  oldest Atmos release with every feature this ADR uses: the `providers`
  section rendered as an override file, `settings.validation` with OPA,
  `!terraform.output`, helmfile components, stack `dependencies.tools`,
  `atmos describe stacks`, and `ATMOS_COMPONENTS_TERRAFORM_COMMAND`. PR 1
  sets it from Atmos's changelog. CI runs `atmos validate stacks` and one
  emulator plan on the floor as well as on the version the catalog develops
  against, so a feature from a newer release fails until the floor is
  raised in its own PR. `upstream-drift` reports new Atmos releases.
- **Kubernetes minor versions** follow a separate rule, because Dependabot
  doesn't see them, and because two of the three platforms move the minor
  themselves:
  - **EKS Auto Mode** doesn't upgrade the control plane, so
    `kubernetes_version` in `stacks/catalog/k8s/baseline.yaml` pins the
    minor. A stack-layer rule (D6) fails a SOC 2 stack whose minor is within
    60 days of the end of EKS standard support, so no cluster drifts into
    extended support and its extra charge.
  - **AKS Automatic** always upgrades the cluster, on the stable channel to
    minor N-1 (Microsoft's AKS Automatic documentation), and **GKE
    Autopilot** always upgrades within its release channel (Google's
    Autopilot documentation). There, `kubernetes_version` is only the
    version a new cluster starts on; the component then ignores the
    cluster's version, so a plan never fights the platform. The stack picks
    the GKE release channel (`regular` by default) and both platforms'
    maintenance windows. Pausing upgrades (GKE maintenance exclusions) is
    the adopter's call, recorded as an exception with an expiry.
  - **The catalog tests a minor before the platforms reach it.**
    `compliance/k8s-support.yaml` records, per cloud, each minor's
    standard-support dates and when each channel moves to it. The
    `upstream-drift` workflow opens an issue when any of the three is about
    to offer or move to a minor the catalog hasn't tested, and that minor's
    PR runs the emulator tests with the emulators' k3s image set to it
    (floci-gcp's `FLOCI_GCP_SERVICES_GKE_DEFAULT_IMAGE`, and the
    equivalent setting on Floci and floci-az where it exists; where it
    doesn't, that is an emulator gap with an expiry). AKS Automatic also
    stops an upgrade when the cluster uses deprecated APIs, which the
    adopter must fix.

### D6. OPA enforces the SOC 2 controls at three layers

SOC 2 is a set of criteria, not a technical benchmark. Each rule cites the
**SOC 2 criterion** (CC6.x, CC7.x, and so on) and the **catalog control** it
implements. `compliance/controls.yaml` lists the catalog controls, the
criteria each supports, and the CIS benchmark section it addresses (D13),
without CIS item numbers. Citations are written in `# METADATA`
`custom.controls`. Every ID cited must exist in `compliance/controls.yaml`,
and a generated matrix in `docs/compliance.md` shows coverage per cloud.
The controls list is the configuration standard SOC 2's CC7.1 asks for, and
the mapping is the catalog's own reading of the criteria. The adopter's
auditor judges both for a real assessment.

**SOC 2 scope.** The catalog addresses the Security (common criteria) and
Availability categories, and part of Confidentiality. `catalog` means a
catalog component and its rules meet the criterion's technical part;
`shared` means the catalog supplies the mechanism and the adopter supplies
the people, process or decision; `adopter` means the catalog has no part in
it. The cloud provider's own SOC 2 report covers what it runs, such as
physical security.

| Criteria | Scope | What the catalog supplies |
|---|---|---|
| CC1–CC4: control environment, communication, risk assessment, monitoring of controls | adopter | nothing |
| CC5: control activities | shared | the control list and its rules (CC5.2, technology controls); the adopter selects and owns them |
| CC6.1: logical access, encryption at rest | catalog | workload identity, cloud-identity cluster access with local accounts off, private endpoints, customer-managed keys with rotation (D13); human sign-in, SSO and MFA are the adopter's identity provider's |
| CC6.2, CC6.3: granting, changing and removing access | shared | a namespace-scoped owner group per namespace (D6), the break-glass group and the break-glass alert (D13); group membership and access reviews are the adopter's |
| CC6.4, CC6.5: physical access, disposal of assets | adopter | nothing; the provider's report covers the data centers |
| CC6.6: boundary protection | catalog | no public interfaces (D14), private networking and endpoints, NAT, deny-all default security groups (D2, D11), default-deny network policies (below) |
| CC6.7: data in transit | shared | encrypted cloud APIs and backup traffic, and TLS on the internal Gateways (D14); encryption between services is the adopter's |
| CC6.8: unauthorized or malicious software | shared | allowed registries, digest-pinned images and signature verification (D16), Pod Security `restricted`, Gatekeeper; signing the adopter's images and protecting the signing keys are the adopter's |
| CC7.1: configuration and vulnerability detection | shared | the control list as the configuration standard, plan rules, Gatekeeper audit with daily evidence snapshots (D15), Dependabot and Trivy for the catalog's own images (D10); scanning the adopter's images is the adopter's, and SOC 2 stacks must name the scanner (D15) |
| CC7.2: monitoring for anomalies | shared | control-plane audit logs with retention (D13) and export outside the cluster's account, baseline alerts on each cloud's managed Prometheus, and room for the adopter's threat detection, which SOC 2 stacks must name (D15) |
| CC7.3–CC7.5: incident evaluation, response, recovery | shared | restore runbooks and scripts (D12); incident response is the adopter's |
| CC8.1: change management | shared | for the catalog's own changes, branch protection, required checks and human approval (D10) and releases (D8); for the adopter's deployments, the same stack and plan rules run in its pipeline, whose approvals are its own, and `make evidence` keeps their results in write-once storage (D15) |
| CC9.1: business disruption | shared | HA by default, protected backups and a tested restore into a new cluster (D12); recovery targets, regional failover and continuity planning are the adopter's |
| CC9.2: vendors and partners | adopter | nothing |
| A1.1: capacity | shared | serverless compute the platform scales, and per-namespace quotas and limit ranges (D6); cloud quotas and capacity planning are the adopter's |
| A1.2: backup and recovery infrastructure | catalog | Velero, protected and replicated backup storage, surviving state (D12) |
| A1.3: recovery testing | shared | the restore drill script and the required schedule (D12); the adopter runs drills and keeps the records |
| C1.1, C1.2: protecting and disposing of confidential information | shared | encryption at rest and retention settings; the adopter classifies its data and sets retention |
| Processing Integrity, Privacy | adopter | nothing; they depend on the applications |

`docs/compliance.md` refines this per control and per cloud.

| Layer | Tool | Checks | Runs |
|---|---|---|---|
| 1. Stack | Atmos `settings.validation` (`schema_type: opa`) | the shared cluster inputs, for stacks whose `settings.compliance` lists `soc2` | `atmos validate stacks` (existing CI job), and automatically before every plan/apply |
| 2. Plan | `opa eval` on `<engine> show -json` | the resources the engine will actually create: endpoint access, encryption, logging, node security | emulator plan job, once per engine |
| 3. Runtime | OPA Gatekeeper + `gatekeeper-library` constraint templates, plus Pod Security Admission `restricted` | admission control and audit inside the cluster | in-cluster; CI on the emulators' k3s clusters |

Choices inside D6:

- **One constraint library, delivered two ways.** On EKS and GKE, Gatekeeper is
  installed by an Atmos helmfile component. We don't use GKE Policy Controller,
  which brings its own Gatekeeper. AKS Automatic already runs Gatekeeper through
  the Azure Policy add-on, and a second Gatekeeper beside it isn't supported, so
  on AKS the same constraint templates are delivered as Azure Policy custom
  definitions for Kubernetes and assigned to the cluster. The Rego, the
  constraints and their tests are shared; only the delivery differs, and the
  in-cluster deny tests run against both. The AKS path is untested on floci-az,
  which has no Azure Policy add-on, and Gatekeeper on GKE Autopilot is untested
  too, since floci-gcp doesn't apply Autopilot's restrictions. Both are
  first-deployment checks (D12). AKS Automatic's own deployment safeguards and
  baseline Pod Security stay on; the catalog's constraints are stricter, and the
  `velero` namespace is excluded from both, as in the Pod Security exemption
  below. Enforcement is `deny` on stacks with a compliance profile and `warn`
  elsewhere. Rules that need other objects (a namespace's network policies, role
  bindings) use Gatekeeper's replicated data and run in audit, because admission
  can't see an object that doesn't exist yet; their audit results are the
  evidence (D13), kept by the daily evidence snapshot (D15).
- **Gatekeeper fails closed on SOC 2 stacks.** The Gatekeeper chart's
  validating webhook defaults to `failurePolicy: Ignore` (Gatekeeper's
  documentation, checked 2026-12-15), so while Gatekeeper is unreachable
  nothing is enforced, D16's signature check included. SOC 2 stacks set
  `validatingWebhookFailurePolicy: Fail` and run Gatekeeper with at least
  three replicas spread across zones and a PodDisruptionBudget.
  `kube-system`, `gatekeeper-system` and the platform agents' namespaces
  are excluded, so the cluster and Gatekeeper itself can always recover,
  and webhook errors raise an alert (D15). Other stacks keep the default.
  On AKS Automatic the Azure Policy add-on manages its own Gatekeeper,
  whose failure policy the catalog can't set; its setting is a
  first-deployment check (D12), and if it fails open that is a stated
  limitation on Azure.
- **Plan rules match typed resources** (`aws_eks_cluster`,
  `google_container_cluster`, and the azurerm resources around the AKS
  cluster). Owning the code means the resource shapes are known and stable.
  The AKS cluster itself is an `azapi_resource` (D2), so its rules read the
  `body` at the pinned API version, and a test fails if the API version
  changes without the rules being reviewed.
- **Image-source rules don't assume a cache.** The Gatekeeper allowed-registries
  constraint takes its list from stack config. That list holds the upstream
  registries, plus the cache endpoint only when D9 is turned on. Where an
  image comes from and whether it can be trusted are separate checks: D16
  verifies digests and signatures whichever registry serves the image.
- **Default-deny network policy (CC6.6).** Each cluster component turns on
  NetworkPolicy enforcement: Auto Mode's network policy controller on
  EKS, Azure CNI Overlay powered by Cilium on AKS Automatic, and Dataplane
  V2 on GKE Autopilot. A Gatekeeper
  constraint requires every namespace outside the system namespaces to hold
  a default-deny `NetworkPolicy` for ingress and egress, so traffic is
  allowed only by explicit policies. The policies are created with the
  namespace by the `k8s/namespaces` component (D13), together with a DNS
  egress rule to kube-dns, since egress is denied too; the constraint runs
  in audit and reports any namespace created another way. The catalog's own
  namespaces (`gatekeeper-system`, `velero`, `external-secrets`) get
  allow rules for what they need (the API server, and object storage or the
  cloud secret store). In the GKE 2.0.0 benchmark this is a Level 2 item,
  and Level 1 asks only that the CNI enforces network policies; the
  mapping files record its level on each cloud (D13).
- **Tenancy: one cluster per stack, soft isolation inside it.** A cluster is
  a component instance in one `{tenant}-{environment}-{stage}` stack, so it
  never spans stages, which keeps production apart from everything else
  (CC8.1). Inside a cluster, the workloads of one tenant share it by
  namespace. Namespaces are not a hard security boundary (the Kubernetes
  multi-tenancy documentation), and on the serverless platforms pods from
  different namespaces can share a node the provider chose. The catalog
  therefore promises soft isolation within a cluster, between workloads
  that trust each other, and nothing stronger. Untrusted tenants, different
  data classifications or separate audit scopes get separate stacks, and so
  separate clusters, with no catalog code; the adopter guide says so. Each
  namespace is declared once in the stack's `namespaces` map (D3), which
  both the cluster component and `k8s/namespaces` read:
  - **An owner group per namespace.** The cluster component grants it
    namespace-scoped access through the cloud's mechanism: an EKS access
    entry whose access policy is scoped to that namespace, an Azure RBAC
    role assignment at the namespace's scope, or a RoleBinding to the
    Google Group on GKE. There is no cluster-wide operator role.
  - **A `ResourceQuota` and `LimitRange`** in every workload namespace,
    with catalog defaults a stack can raise, so one workload can't starve
    the others (A1.1).
  - **Gatekeeper rules:** a namespace without the label `k8s/namespaces`
    sets is denied, apart from the system and catalog namespaces, so
    namespaces come only from stack config; and route hostnames must be
    unique across namespaces, through a catalog-owned constraint, since
    there are no `Ingress` objects (D14).
  - **A plan rule** fails a workload identity binding (a Pod Identity
    association, a federated credential's subject, a GKE principal) whose
    Kubernetes namespace and service account aren't a namespace the stack
    declares, so one namespace's workload can't take another's cloud
    identity.
  - **Network policy is enforced on every emulator,** so the in-cluster
    deny tests (PR 6) test it on all three
    ([evidence](0001-evidence.md#network-policy-on-the-emulators-2026-12-15)).
- **Pod Security exemptions are explicit.** Velero backs up volumes with
  its CSI snapshot data mover and the node agent's `hostPath` turned off
  (D12), so nothing in the `velero` namespace mounts the host. Its data
  mover pods must run as root (Velero's documentation, checked
  2026-12-15), which `restricted` refuses, so the namespace is labelled
  `baseline`, not `privileged`, and is excluded only from the Gatekeeper
  constraints that require a non-root user. That exemption is an entry in
  `compliance/exceptions.yaml` like any other, with the controls it
  affects. No other catalog namespace is exempt.
- **Accepted gaps go in `compliance/exceptions.yaml`** (the catalog's) or
  `compliance/exceptions.d/<adopter>.yaml` (an adopter's, D1), with an owner,
  the controls affected and an expiry date of at most one year. A CI rule
  reads both and fails on expired or malformed entries.

### D7. CI/CD runs on Floci emulators only, on both engines

**No live cloud accounts.** Every pipeline that plans, applies, deploys or
releases targets Floci, floci-az or floci-gcp running in the CI job's own
Docker. No workflow holds cloud credentials, cloud-side OIDC trust is not set
up, and no account IDs, subscription IDs or project IDs are stored in the
repo's secrets or variables. Live-cloud deployment happens only in adopters'
own pipelines, in their fork or their own repo (D1).

**Enforced by policy, not convention.** A Rego rule in
`stacks/schemas/opa/ci/workflows.rego` checks every file in
`.github/workflows/` and fails the PR if a workflow:

- requests `id-token: write` or `permissions: write-all`;
- reads a secret or variable named like a cloud credential (`AWS_*`, `ARM_*`,
  `AZURE_*`, `GOOGLE_*`, `GCP_*`, `CLOUDSDK_*`);
- uses a cloud login action (`aws-actions/configure-aws-credentials`,
  `azure/login`, `google-github-actions/auth`);
- triggers on `pull_request_target`;
- merges PRs or turns on auto-merge (`gh pr merge`, auto-merge actions,
  `enablePullRequestAutoMerge`). No workflow merges anything (D10);
- grants `contents: write` or `pull-requests: write`, except
  `release-please.yml`, which needs them to open the Release PR and tag
  releases (matched by path). It still can't merge;
- sets a cloud endpoint variable (such as `AWS_ENDPOINT_URL` or
  `ARM_METADATA_HOSTNAME`) to anything other than a local emulator address;
- references an action by tag or branch instead of a full-length commit
  SHA (with the version as a comment, which Dependabot's `github-actions`
  updates keep current, D10). A tag can be moved to other code, which is
  the same risk D8 and D16 close for releases and images. The repository
  also turns on GitHub's "require actions to be pinned to a full-length
  commit SHA" setting (`sha_pinning_required`; GitHub's documentation,
  checked 2026-12-15), and the rule gives forks the same check without it;
- has no top-level `permissions:` block, so no workflow falls back to the
  repository's default token permissions.

Literal dummy credentials that emulators expect (for example
`AWS_ACCESS_KEY_ID: test`, as `floci-smoke` sets today) are allowed. They are
plain values, not secret or variable reads, and they're useless against a real
cloud. The rule has its own `opa test` fixtures, and the exceptions file can't
waive it.

**Forks that deploy.** A fork that deploys to real clouds from its own
pipelines needs credentials, which this rule forbids. The rule therefore reads
an adopter-owned list of deploy workflows (`.github/live-deploy-workflows.yaml`,
empty in the catalog). Only the workflows listed there may log in to a cloud,
and only through OIDC (`id-token: write` with a cloud login action). Stored
cloud keys stay forbidden everywhere, and every other rule above still applies
to every workflow, the listed ones included.

**Emulator wiring is stack configuration, not component code.** Emulator stacks
(`stacks/deploy/<cloud>/floci.yaml`) point providers at the emulator. They use
Atmos's `providers:` section, rendered as a `providers_override.tf.json` that
both engines read, plus the providers' endpoint environment variables.
Components contain no emulator branches. This replaces today's `floci-plan` hack
that deletes the vendored `provider.tf`.

**CI state lives in the emulator.** Each emulator job first applies
`<cloud>/tfstate-backend` to the emulator with local state, exactly as the
bootstrap does (D2), then runs every other component with the emulator's
object store as its backend: S3 on Floci, Blob Storage on floci-az, GCS on
floci-gcp. So `!terraform.output` wiring reads real state, and the
bootstrap is tested on every run. The state lasts only as long as the job.

Every backend the catalog supports, S3 native locking and azurerm with Entra ID
included, works with locking on its emulator under both engines
([evidence](0001-evidence.md#state-backends-on-the-emulators-2026-12-15)), so
there's no local-state fallback. The emulator settings live only in the CI
backend override that the emulator jobs render, never in stacks or components:

- **S3:** `endpoints.s3` (and `endpoints.dynamodb` if used),
  `use_path_style`, and the `skip_*` credential and region checks.
- **azurerm:** the backend has no endpoint setting, so the job maps
  `<account>.blob.core.windows.net` and `login.microsoftonline.com` to
  floci-az (container `--add-host` or the runner's hosts file), sets
  `SSL_CERT_FILE` to floci-az's certificate, and sets `use_cli = false`.
  Entra ID auth is the default, so CI state needs no storage account key,
  the same as a real stack using workload identity; the access-key path
  stays tested for adopters who use it.
- **GCS:** `storage_custom_endpoint` pointing at floci-gcp's
  `/storage/v1/` path and a dummy `access_token`.

**What runs:**

- Every engine-dependent job runs in a matrix over `engine: [terraform,
  opentofu]`, selected through `ATMOS_COMPONENTS_TERRAFORM_COMMAND`. Both legs
  are required checks.
- **Every PR, per engine:**
  - `fmt -check`, `init -backend=false`, `validate` and `test`
    (mocked providers) for every catalog-owned component;
  - the same `init` + `validate` for each legacy vendored component;
  - `tflint` with the AWS, Azure and Google rulesets;
  - `atmos validate stacks` (layer 1), `opa test` on all Rego, and the
    shared-interface lint (D3).
- **Emulator job:** plan, the plan policy (layer 2), apply where the emulator
  supports it, then destroy. It runs per engine and per cloud. The k3s-backed
  clusters also run the Gatekeeper install, a known-bad manifest that must be
  denied (layer 3), and the backup-and-restore test (D12).
  - **Which clouds run is derived, not hard-coded.** A setup step reads
    `atmos describe stacks` and starts a leg only for the clouds whose
    components the deploy stacks actually use. In the catalog, the examples
    cover all three, so all three run. In a fork that deploys only to Azure,
    only the floci-az leg runs, and AWS and GCP never block its PRs.
  - Emulator gaps are tracked as exceptions with an expiry, not skipped
    silently.
  - **Platform admission rules are reproduced in CI.** The emulators run
    plain k3s, so a workload that GKE Autopilot or AKS Automatic would
    refuse (a privileged container, a write-mode `hostPath`) would pass
    there. The emulator stacks therefore add Gatekeeper constraints that
    copy those platforms' documented restrictions, with the same
    exemptions the catalog configures in production (root for the
    `velero` data mover), so CI fails where the real platform would. The
    one emulator-only exemption is the node agent's `hostPath` for
    file-system backup, which CI uses because the emulators have no CSI
    snapshots (D12).
  - **The clusters have no internet access.** The job first pulls every image it
    pins (the emulators, k3s, the k3s system images for each pinned k3s release,
    and the test workloads), saves them to one tarball, and adds a `DOCKER-USER`
    rule on the runner that rejects container traffic to anything outside the
    private address ranges. Then it starts the emulators and, as each cluster
    comes up, imports the tarball into its node (`ctr -n k8s.io images import`);
    k3s retries the system pods by itself once their images are there. So a
    wiring mistake fails instead of reaching a real cloud, and an image the
    stacks forgot to pin fails to pull. The rule, not a Docker `--internal`
    network, is what cuts access: k3s exits on a network with no default route,
    and Floci and floci-gcp also attach their k3s containers to `bridge` and to
    networks they create themselves (Floci's VPC networks). The rule covers
    every network, and doesn't touch the runner's own traffic, so `terraform
    init` and the host's `docker pull` still work. Each emulator's pods reach it
    by IP; Floci's also by container name. The image list per k3s release is
    part of the pinned set, so a k3s bump that needs a new system image fails
    the job until the list is updated. Checked on all three emulators on
    2026-12-15
    ([evidence](0001-evidence.md#no-internet-access-for-emulator-clusters-2026-12-15)).
  - Each cloud's leg starts non-blocking, like today's `floci-smoke`, and
    becomes required once it is stable on both engines. Emulators are the only
    integration signal, so every leg is expected to become required.
- **CD is the release gate.** On the release-please Release PR, the full
  emulator end-to-end run (apply every example stack, Gatekeeper deny tests,
  backup and restore, destroy) must pass on both engines for every cloud the
  repo deploys to before the PR can merge and tag a version. For the catalog
  that is all three clouds, since it ships all three; a fork gates on its own
  set. "Deployed" in this repo's CD always means deployed
  to an emulator.
- **Emulator versions are pinned** by digest, with the tag as a comment,
  like every image the catalog runs (D16), and bumped in their own PRs.
- **The pull-through cache (D9) is off in every CI stack.** One plan-only
  fixture turns it on with a placeholder secret reference.

### D8. Release and migration

This is breaking for adopters (new component paths, the end of "no committed
Terraform", and the versioning model), so it ships as `feat!` changes. The
catalog is pre-1.0 with `bump-minor-pre-major`, so release-please bumps the
minor version.

New deployments use the catalog-owned components. Existing deployments of the
vendored `vpc` / `vpc-flow-logs-bucket` / `tfstate-backend` keep working, since
those components stay as legacy (D2). Moving a live VPC onto `aws/network` is a
state migration with `import` blocks, not an in-place upgrade. The migration
guide documents it, and nothing forces it.

**Releases can't be changed after they are published.** Adopters take the
catalog by tag (D1), and a Git tag can be moved. The repository turns on
GitHub's immutable releases (GitHub's documentation, checked 2026-12-15):
once a release is published, its tag stays on its commit and can't be
deleted while the release exists, a deleted release's tag name can't be
reused, and GitHub generates a release attestation for the tag and commit.
Immutability applies only to releases published after it is turned on, so
PR 1 turns it on before the first release of the new model. The adopter
guide shows checking a release's attestation, and pinning by commit SHA
for adopters who prefer it.

### D9. Registry pull-through caches are opt-in

Pull-through caches are ECR pull-through cache rules, ACR cache rules and
Artifact Registry remote repositories. They are **off by default** and never a
prerequisite for a working or compliant cluster.

- **Why:** for upstreams that require authentication, such as Docker Hub,
  GHCR or GitLab, each cloud needs a credential: a Secrets Manager secret
  (`ecr-pullthroughcache/` prefix), a Key Vault credential set, or a Secret
  Manager secret. The third-party registry issues that credential to a person
  or an organization, so Atmos and Terraform can't create it. Passing its value
  through IaC would also write it into state. Some upstreams need no
  credential (for example ECR Public), but the feature stays opt-in as a whole
  so there is one switch to reason about.
- **How:** `pull_through_cache.enabled` defaults to `false`. An adopter turns
  it on per stack and lists the upstreams. Each upstream that needs
  authentication names an **existing** secret by name or ARN. The components
  never create the secret and never hold its value. Adopters create it out
  of band, before the plan.
- **Guardrails:**
  - An HCL `validation` block, and a stack-layer rule (D6, layer 1), fail when
    the cache is enabled for an upstream that needs authentication but no
    secret reference is set.
  - The stack rule also fails if a credential value, rather than a reference,
    appears in stack configuration.
  - When the cache is enabled, its endpoint is added to the allowed-registries
    list (D6).
- **Not a SOC 2 control here.** The cache helps with availability and supply
  chain, but the catalog doesn't claim it for any criterion. Image provenance
  is enforced through the allowed-registries constraint and the digest and
  signature checks (D16) whether or not a cache is used.

### D10. Dependabot raises remediation PRs; people approve them

**What Dependabot can and can't see.** The GitHub Advisory Database covers
Composer, Erlang, Go, GitHub Actions, Maven, npm, NuGet, pip, Pub, RubyGems,
Rust and Swift. It does **not** cover Terraform, OpenTofu, Docker or Helm.
Dependabot *alerts* and *security updates* therefore fire for our GitHub
Actions and any tooling packages, but never for providers, container images or
charts. For those, Dependabot *version updates* are what deliver CVE fixes, and
a scanner (below) is what detects that a fix is needed.

**Ecosystems configured** (`.github/dependabot.yml`):

| Ecosystem | Covers | CVE-driven security updates |
|---|---|---|
| `github-actions` | workflow actions (already configured) | yes |
| `terraform` | `required_providers` in every catalog-owned component's `versions.tf` | no: version updates |
| `docker-compose` | emulator images, pinned in `ci/emulators.compose.yaml` instead of inline `docker run` tags | no: version updates |
| `helm` | Gatekeeper, Ratify (D16), Velero and External Secrets Operator, each as a local wrapper `Chart.yaml` that depends on the upstream chart and that its helmfile component deploys. Dependabot also bumps the images the charts reference, including Velero's plugin images | no: version updates |
| any tooling ecosystem we add (for example `gomod` for test helpers, `pip` for scripts) | | yes |

Rules:

- The `opentofu` ecosystem is not configured. Providers are declared only in
  `versions.tf` (D4), which the `terraform` ecosystem already covers.
- The `terraform` ecosystem is enabled only for catalog-owned components, not
  `overlays/`. The `CLAUDE.md` note that it is deliberately disabled is
  replaced.
- The tool pins (`.tool-versions`, every CLI, D5), the Atmos floor and the
  legacy overrides stay with `upstream-drift` (D5), since Dependabot has no
  ecosystem for them. Its issues get the same human-approved bump PRs.

**Schedule.** Version updates run daily for `terraform`, `docker-compose` and
`helm`. A provider, image or chart fix then lands within a day of its release,
even though no advisory will trigger it. Updates are grouped per ecosystem to
keep the PR count manageable. Security updates are never delayed by grouping or
cooldown.

**Detection.** Because the advisory database is blind to these ecosystems, a
Trivy job scans on every PR and daily on `main`:

- the emulator, Gatekeeper, Ratify, Velero (server, plugins, node agent)
  and External Secrets Operator images, for CVEs;
- the catalog-owned HCL, for misconfiguration.

A CVE rated HIGH or CRITICAL with a fixed version available fails the job.
On `main` it opens an issue, so a fix that needs more than a version bump
isn't silently missed. Accepted findings go in `compliance/exceptions.yaml`
with an owner and an expiry, the same as other gaps.

**Human approval, no auto-merge.** Dependabot opens PRs automatically, and
nothing merges automatically:

- Branch protection on `main` requires the D7 checks and **one approving
  review** for every PR, Dependabot's included. Repository auto-merge stays
  disabled, and no workflow merges PRs (the D7 workflow rule enforces this).
- The reviewer checks that the D7 checks passed, reads the changelog of the
  bumped dependency, and gives a major version extra scrutiny, since a new
  major is adopted only in its own PR (D5).
- Security updates are labelled `security` and reviewed first.
- Dependabot is the PR author, so a sole maintainer can approve its PRs.
  GitHub only blocks approving your own PRs.

**Reaching adopters.** Adopters take releases (by tag or by merging a
release into their fork, D1), so a fix on `main` doesn't
protect anyone until it is released. Dependabot commits use the
`fix(deps):` prefix, so release-please opens a patch Release PR, and that
Release PR still needs the emulator end-to-end gate (D7) and a maintainer's
approval, like any other PR.

### D11. Networking built for zone failure

Each `<cloud>/network` component is designed so that losing one zone doesn't
cut a cluster off.

- **Three zones by default.** The network creates private node subnets and
  private-endpoint subnets in each of `zone_count` zones (default 3, from the
  D3 interface). The SOC 2 profile rejects fewer than 3 (D12).
- **Egress with no single point of failure:**
  - AWS: one NAT gateway per zone, each zone's subnets routed to their own. A
    single shared NAT gateway would take down egress for every zone when its
    zone fails.
  - Azure: AKS Automatic runs in the catalog's own virtual network (its
    custom virtual network option), not the managed one, so that egress,
    private endpoints and flow logs are the network component's. One
    **StandardV2** NAT gateway with StandardV2 public IPs is attached to the
    node subnets. StandardV2 is zone-redundant by default:
    Azure spreads it across every zone in the region, and `zones` must be
    left unset (azurerm `azurerm_nat_gateway` supports `StandardV2` from
    4.67.0, inside the `~> 5.16` pin). Node subnets therefore don't need to
    be split per zone for egress. (Checked 2026-12-14.)
    - Microsoft lists a user-assigned NAT gateway as an option for AKS
      Automatic on a custom virtual network. That it accepts a
      **StandardV2** gateway is unverified, and is the first check in
      PR 5.
    - No fallback region support. In regions without StandardV2 (currently
      Canada East, India South Central, Sweden South and West India), a
      zone-redundant egress would need one zonal Standard gateway per zone
      and the nodes pinned to each zone's subnet, and AKS Automatic has no
      node pools to pin. The catalog therefore doesn't deploy AKS in those
      regions: a `validation` block rejects them, and a fork that must use
      one builds an AKS Standard cluster with zonal node pools (D1).
  - GCP: Cloud NAT is a regional service and needs no per-zone copies.
  - **Egress filtering is the adopter's, without a fork.** Network policies
    hold pods to their declared egress (D6), but nodes and platform
    components can reach any internet address through NAT. Each network
    component takes an optional `egress.next_hop` that replaces the NAT
    default route with the adopter's firewall or transit network (a route
    to a transit gateway or firewall endpoint on AWS, a user-defined route
    on Azure, a route to an internal load balancer on GCP). The firewall
    and its rules are the adopter's. With a next hop set, the private
    endpoints above still carry the cloud services' traffic.
- **Less dependence on egress.** The services a cluster needs are reached
  privately: AWS VPC endpoints (ECR, S3, KMS, CloudWatch Logs, STS), Azure
  Private Endpoints (ACR, Key Vault, Storage) and GCP Private Google Access.
  This also narrows the egress that private clusters need for D9's upstream
  registries.
- **An address plan that never needs renumbering.**
  - Each adopter keeps its CIDR allocations in its own stacks, and a CI lint
    over `atmos describe stacks` fails on overlapping ranges among the stacks
    it deploys: across regions always, and across clouds when it uses more
    than one. A DR region (D12) or later peering then never collides.
  - Pod addressing follows each cloud's default for its CNI. On AWS, the VPC
    CNI gives pods VPC addresses, so node subnets are sized for pods (or use
    prefix delegation). AKS uses Azure CNI Overlay and GKE uses VPC-native
    secondary ranges, which keep pod addresses out of the subnet.
- **Zone-redundant ingress.** Subnets carry what each cloud's load-balancer
  integration needs (on AWS, the `kubernetes.io/role/internal-elb` tag) so
  internal load balancers span every zone. No subnet carries the
  `kubernetes.io/role/elb` tag that marks subnets for internet-facing load
  balancers (D14).
  Region-level failover isn't part of the catalog (D1, D12).
- **Flow logs and the deny-all default** from D2 apply to every zone's
  subnets.

### D12. High availability and disaster recovery

The design detail (per-cloud protection, Velero's identity and permissions,
the runbooks, drills and the CI test's emulator settings) is in
[`docs/disaster-recovery.md`](../disaster-recovery.md). This section records
the decisions.

**HA (zone failure) is the default.**

- **Control plane:**
  - EKS's control plane is managed across zones; nothing to configure.
  - AKS Automatic includes the uptime SLA.
  - GKE Autopilot clusters are regional.
- **Compute:** the platform places nodes across the network's zones, using
  every zone's subnets, and replaces, patches and upgrades them. AKS and
  GKE get maintenance windows; EKS Auto Mode's node replacement is bounded
  by its disruption settings and the workloads' PodDisruptionBudgets.
- **Workloads:** Gatekeeper (D6) requires a PodDisruptionBudget and zone
  topology spread for workloads with more than one replica, using
  `gatekeeper-library` templates where they exist and catalog-owned templates
  where they don't.

**Recovery means rebuilding the cluster and restoring its backups.** The
same procedure covers a lost cluster, a failed upgrade and a lost region:

- **A new cluster comes from the same stack.** The catalog imports with
  another `environment` (for example `use1` and `usw2`) produce a second
  network and cluster from the same code, so rebuilding is an `atmos`
  apply, not a runbook of manual steps. Recovery stays within the
  adopter's cloud; failing over to a different cloud is out of scope.
- **Recovery targets are the adopter's.** The catalog sets no RTO or RPO.
  It exposes the backup schedule and retention (`backup.schedule`, daily by
  default, and `backup.ttl`, 30 days, D3), and the RPO the backups give is the
  schedule's interval plus the time the bucket takes to copy them to the
  other region. The restore drill records how long each phase took, so
  the adopter can measure its RTO.
- **Regional failover is fork territory (D1).** A warm standby cluster,
  DNS failover and active-active designs depend on the applications and
  their data, so a fork builds them. The catalog creates no DNS records.
- **Velero on every cloud,** installed by an Atmos helmfile component like
  Gatekeeper and for the same reason: one backup tool and one restore
  procedure on every cloud, instead of AWS Backup, Azure Backup for AKS and
  Backup for GKE, which each work differently.
  - **Workload identity, no static keys.** The cloud side is Terraform in
    `<cloud>/backup-storage`, next to the bucket it grants access to. On
    AWS the default is EKS Pod Identity, not IRSA: Auto Mode includes its
    agent and a role needs no trust policy per cluster. `aws/eks` still
    creates the cluster's IAM OIDC provider, so IRSA stays available.
  - **Volume data goes into the backup bucket** through Velero's CSI
    snapshot data mover, since a CSI snapshot stays in its own region. On
    all three clouds the node agent runs with its `hostPath` turned off
    (`--node-agent-disable-host-path`), which Velero documents as possible
    for the data mover; only file-system backup needs it. Each platform's
    disk CSI driver supports snapshots, so file-system backup is used only
    on the emulators (below).
  - **No privileged workload, so no Autopilot allowlist.** Autopilot
    refuses privileged containers and write-mode `hostPath` volumes
    unless an allowlist matches, and allowlists a customer writes are off
    for every organization until an administrator enables them through an
    organization policy (Google's documentation, checked 2026-12-15). The
    data mover asks for neither; its pods run as root, which the `velero`
    namespace's `baseline` label allows (D6). Whether Autopilot and AKS
    Automatic admit the node agent and data mover pods unchanged is a
    first-deployment check, as is the pinned Velero chart's node-agent
    security context.
  - **Fallbacks on GKE, in order,** each an exception with an owner and an
    expiry: a customer-owned allowlist that the adopter's organization
    enables; then Backup for GKE for volume data. Backup for GKE is the
    weaker fallback: a second restore procedure on one cloud, and Google
    warns that a restore can fail when the disk's key isn't in the
    backup's region, which D13's per-region disk keys make likely in a
    cross-region rebuild.
  - **Kopia's repository password is generated,** kept in the cloud's
    secret manager, replicated to the DR region and synced by External
    Secrets Operator (D13). Velero's default is a fixed, published value,
    and a password kept only in the lost cluster can't decrypt the backups.
- **Backups survive a region loss and a hostile delete**
  (`<cloud>/backup-storage`):
  - The bucket is replicated to, or located in, another region.
  - Backups are protected for their retention period by a control that
    keeps old versions rather than refusing writes, since Velero and Kopia
    overwrite and delete in normal operation: S3 Object Lock in compliance
    mode, a locked version-level immutability policy on Azure, and 90-day
    soft delete on GCS, with an organization policy and a project lien
    closing the gaps soft delete leaves.
  - Velero's identity gets object access only, never the bucket's
    configuration, so it can't change the protection.
  - The lock period equals `backup.ttl`, which a stack rule checks, and
    lifecycle rules free storage
    once it passes; on GCS deleted data is billed for the full 90 days.
  - Backups are encrypted with a key that stays usable when the primary
    region is lost.
- **State must survive too.** Rebuilding needs Terraform state. Each region's
  stacks keep state in a backend in their own region, so losing the primary
  region doesn't block applying the DR stack. Backends are versioned and
  replicated to the other region, so the primary's state isn't lost either.
- **Failed backups raise an alert (A1.2, CC7.2).** The Velero component ships
  Prometheus alert rules for a schedule that hasn't completed in time, a
  failed or partly failed backup, and an unavailable backup location. They
  are evaluated by each cloud's managed Prometheus and routed to the
  stack's alert destination (D15).

**Restore drills in the adopter's cloud (A1.3).** SOC 2 needs restores of
the adopter's own backups, tested on a schedule, with records kept for the
audit period. The Velero component ships the drill as a script, the `soc2`
profile requires a drill schedule (quarterly by default), and the adopter
keeps the records. The catalog's emulator test is what keeps the script
working.

**First-deployment checks.** Some of this design can only be proven in a
real cloud, which the catalog never touches (D7):

- Velero's node agent and data mover pods with the host path off, the
  pinned chart's security context, and CSI snapshot support on AKS
  Automatic and Autopilot (D12);
- Gatekeeper on GKE Autopilot, and the Azure Policy delivery on AKS
  Automatic with its webhook failure policy (D6);
- AKS Automatic with a StandardV2 NAT gateway (D11);
- disk keys on AKS Automatic and the CMEK StorageClass on Autopilot (D13);
- the Defender for Containers sensor on AKS Automatic (D15);
- Ratify through Azure Policy on AKS Automatic, and Ratify's
  high-availability setup on each platform (D16);
- the providers' node statements behind the CIS node items (D13).

The adopter guide lists them, each adopter runs them on its first
deployment and after platform changes, and the catalog records what
adopters report.

**Profiles.** `stacks/mixins/availability/standard.yaml` is the default and
sets everything above. `minimal.yaml` (one zone of subnets, one NAT gateway,
backups optional) is for sandboxes and is rejected on stacks with the SOC 2
profile. The serverless modes keep their control planes regional or
SLA-backed in every profile.

**Enforced by policy.** On SOC 2 stacks, rules cite A1.2 (backup and recovery
infrastructure) and A1.3 (recovery testing):

- the stack layer requires `zone_count >= 3`, the `standard` profile,
  `backup.enabled`, a backup location outside the cluster's region, and a
  named Kopia repository password secret;
- the plan layer checks resource shapes: Auto Mode on, the AKS Automatic
  SKU, Autopilot on, NAT that survives a zone (one gateway
  per zone on AWS and Azure Standard, a StandardV2 gateway on Azure, Cloud
  NAT on GCP), and, on the backup bucket, replication plus the cloud's
  protection: Object Lock in compliance mode on AWS, a locked version-level
  immutability policy on Azure, and 90-day soft delete with *no* retention
  policy on GCP. State backends need versioning, and the same rule applies
  to them: a GCS retention policy on a state bucket would refuse the
  state overwrite every `apply` makes.

**Recovery is tested in CI, on emulators only (D7).** The emulator job backs
up a workload with a persistent volume from one k3s cluster, restores it
into a second, and checks the data. The emulators have no CSI snapshots, so
it uses file-system backup; PR 8 also tries the CSI hostpath driver, which
supports snapshots, on k3s, so the data mover path is tested too. If that
doesn't work, the data mover path is an emulator gap with an expiry. Then,
on every emulator that enforces the cloud's protection (today Floci and
floci-gcp), it deletes the backup, recovers it with the restore runbook's
script, and restores it again. This
proves the catalog's backup and restore code works; it is not an adopter's
SOC 2 evidence (A1.3), which has to come from its own cloud. Emulator gaps
(floci-az versioning and immutability, floci-gcp bucket recovery, and the
identity checks the emulators skip) are exceptions with an expiry, and the
plan-layer rules (D6) check those settings meanwhile.

### D13. CIS Level 1 is an optional layer

**The split.** The catalog's defaults and SOC 2 controls already cover what
the CIS Level 1 profile of the CIS Amazon EKS, Azure Kubernetes Service
(AKS) and Google Kubernetes Engine (GKE) Benchmarks configures (version
2.1.0 on 2026-12-15), and in places go further. What CIS adds on top is
paperwork and tooling: an item-by-item mapping built from benchmark
documents that need a CIS account, node-level scans that only run in a real
cloud, and an update whenever CIS publishes a new version. That cost
belongs to the adopters who are audited against CIS, so:

- **The catalog ships the settings and the controls, not the CIS claim.**
  Every setting in the controls table
  ([`docs/cis-level1.md`](../cis-level1.md)) is a component input with a
  default at least as strict as Level 1, so turning CIS on never means
  editing catalog code (D1). The `soc2` mixin doesn't require CIS, and CIS
  isn't a release gate for the catalog.
- **An adopter turns CIS on** by importing the `cis-level1` mixin and adding
  its mapping under `compliance/cis.d/<adopter>/`. With the mixin on, the
  stack layer refuses any setting below Level 1, and the mapping check
  below runs in the adopter's CI.
- **The catalog never claims compliance.** It says it provides controls
  that support SOC 2 and can be configured to meet CIS Level 1.

**Scope.**

- **Which benchmarks.** The catalog's clusters are EKS Auto Mode, AKS
  Automatic and GKE Autopilot (requirement 10), and each has its own CIS
  benchmark: EKS Auto Mode 1.1.0, AKS Automatic 1.0.0 and GKE Autopilot
  2.1.0 on 2026-12-15. A fork that adds node-based clusters maps the EKS,
  AKS or GKE benchmark for those.
- **Most node items move to the provider.** The platforms own the nodes, so
  the kubelet and node OS items are `provider` items, backed by the
  provider's statement, and the controls table lists the settings the
  platforms still leave to the customer.
- **Level 1 is the floor, not the ceiling.** Where a catalog default is
  stricter than Level 1 (in the GKE 2.0.0 benchmark, default-deny network
  policies, KMS secrets encryption, a private API endpoint and workload
  identity are Level 2 items), the default stays, and the mapping records
  the item as met beyond Level 1.
- **New benchmark versions** are the adopter's to adopt: they update their
  mapping from the new document. The catalog updates the controls table
  when a new version adds a setting the components don't expose yet.

**The adopter's mapping gives every Level 1 item a status.**
`compliance/cis.d/<adopter>/<cloud>-<version>.yaml`, in the format of
`compliance/cis/schema.json`, lists every Level 1 item of that cloud's
benchmark by number, with the adopter's own one-line summary (CIS publishes
its text only to account holders, so the catalog ships none) and one
status:

- `provider`: the cloud manages it (the control plane, and the node OS on
  GKE), with a link to the provider's statement;
- `catalog`: a catalog control enforces it, naming the control and the
  layer (stack, plan or runtime) whose rule checks it;
- `adopter`: it depends on the adopter's own workloads or processes, with
  guidance in the adopter guide;
- `not-applicable`: with the reason.

The catalog ships a check, run when the `cis-level1` mixin is on, that
fails if a Level 1 item has no status, if a `catalog` item names a control
that isn't in `compliance/controls.yaml`, or if the mapping doesn't match
the schema. The catalog tests the check against a fixture mapping with
made-up items, so it needs no CIS content of its own.

**Controls, by benchmark section,** are in
[`docs/cis-level1.md`](../cis-level1.md): for each section of the
benchmarks, the setting each cloud's component uses and the layer whose rule
checks it. Item numbers live only in the adopters' mapping files, because
they differ per cloud and version. The note can change as components are
built, within this decision.

**Runtime controls.** The in-cluster items are met by catalog components,
detailed in the note:

- a `k8s/namespaces` helmfile component creates every workload namespace
  from the stack's `namespaces` map (D6), with Pod Security `restricted`,
  default-deny network policies, a quota and limit range, and a `default`
  service account that mounts no token, since admission can't require
  objects created after the namespace;
- Gatekeeper rules on RBAC bindings and pods, with audit reports for the
  Level 1 items that are judgment calls;
- a namespace-scoped owner group per namespace and one break-glass group
  per cluster, with an alert whenever break-glass is used;
- External Secrets Operator for secrets, through workload identity.

**Node disks and persistent volumes use customer-managed keys.**
`disk_encryption_cmk` (D3) is on by default and the `soc2` profile requires
it. All three clouds already encrypt disks with their own keys; a customer
key adds revocation and rotation the adopter controls, and meets the GKE
Level 2 boot-disk item. It has to be the default because on AKS and GKE
Autopilot the disk key can only be set when the cluster is created, so
adding it later means rebuilding the cluster. Each cluster region gets one
disk key, separate from the Secrets key, since different service agents
need grants on it:

- **EKS Auto Mode:** the NodeClass's `ephemeralStorage.kmsKeyID`, which
  covers the node's root and data volumes, and a StorageClass on
  `ebs.csi.eks.amazonaws.com` with `encrypted: "true"` and `kmsKeyId`. The
  key policy lets the cluster role use the key and create grants.
- **AKS Automatic:** a disk encryption set on the cluster at creation,
  which node auto-provisioning uses for every node, and an Azure Disk
  StorageClass with the same set. The cluster identity reads the set, and
  the set's identity uses the key.
- **GKE Autopilot:** the boot-disk key at creation, and a Persistent Disk
  StorageClass with `disk-encryption-kms-key`. The Compute Engine service
  agent gets encrypt and decrypt on the key.

The catalog's StorageClass is the cluster default, and a Gatekeeper rule
denies a PersistentVolumeClaim that names any other StorageClass. Plan
rules check the NodeClass key, the disk encryption set and the boot-disk
key. Two parts are unconfirmed (Microsoft's and Google's documentation,
checked 2026-12-15) and are first-deployment checks (D12): AKS Automatic
with a disk encryption set, since the documentation covers AKS and node
auto-provisioning but not Automatic by name; and the CMEK StorageClass on
Autopilot, which Google documents for Standard clusters. If Autopilot
doesn't accept it, persistent volumes on GCP use Google-managed
encryption, as an exception with an expiry. The emulators run k3s with no
cloud disks, so only the plan rules apply in CI.

**Key rotation.** Every customer-managed key the catalog creates (for
Kubernetes Secrets, node disks and volumes, and backups, and any a stack
adds through a catalog input) rotates automatically, every
`kms_rotation_days` (a shared input, D3, default 365; the `soc2` profile
requires 365 or less). The plan layer checks it:

- **AWS:** `enable_key_rotation` with `rotation_period_in_days` on each KMS
  key. EKS Secrets encryption and S3 keep working across rotations, since
  AWS keeps the earlier key material.
- **Azure:** a Key Vault key `rotation_policy` with automatic rotation. AKS
  takes the key's versionless ID, so it uses the latest version without a
  cluster update; this needs Kubernetes 1.33 or later and a managed cluster
  identity, which AKS Automatic has (Microsoft's KMS data encryption docs,
  checked 2026-12-15). Earlier versions stay enabled for at least seven
  days after a rotation, as those docs require.
- **GCP:** `rotation_period` on each Cloud KMS key. New writes use the new
  version, and earlier versions stay enabled so existing data can still be
  decrypted.

Destroying a key version is a manual, reviewed step, never automatic.

**Keys can't be destroyed quickly, and clusters can't be deleted by
accident.** Object Lock, immutability and soft delete keep backups (D12),
but a backup whose key is destroyed can't be read, so someone with key
administration rights could defeat that protection. Every catalog key
therefore gets the longest recovery window its cloud allows, checked by
plan rules:

- **AWS:** a KMS deletion waiting period of 30 days, the maximum.
- **Azure:** Key Vault soft delete with 90-day retention and purge
  protection, which can't be turned off once on. PR 5 confirms that AKS
  disk encryption sets require purge protection, as expected. floci-az
  doesn't emulate purging
  ([floci-io/floci-az#971](https://github.com/floci-io/floci-az/issues/971)),
  so the Azure leg tests only the plan rule, as an exception with an
  expiry.
- **GCP:** a destroy-scheduled duration of 30 days or more, which can only
  be set when a key is created (Google's Cloud KMS documentation, checked
  2026-12-15). An organization can enforce a floor through its key
  destruction policy constraint; that is the adopter's.

Scheduling a catalog key for deletion, or disabling it, raises an alert
(D15) while it can still be cancelled. Key administration belongs to a
group separate from Velero's identity and from the namespace owner and
break-glass groups, and the plan layer checks that neither Velero nor the
cluster components can schedule a key's deletion.

`deletion_protection` (D3, default `true`, required on SOC 2 stacks) also
protects the clusters: EKS's `deletion_protection` (AWS documentation,
checked 2026-12-15), GKE's `deletion_protection`, and a `CanNotDelete`
management lock on the AKS cluster. Deleting a cluster then takes a
reviewed change that turns protection off first, so a rebuild (D12) can't
be run destructively by mistake.

**Log retention.** Audit logs, and the compliance evidence (D15), are kept
for `audit_log_retention_days`, a shared input (D3) that defaults to 365.
The `soc2` profile requires at least 365, and the plan layer checks the
CloudWatch log group, the Log Analytics workspace, the GCP `_Default`
bucket and the evidence buckets.

**Measuring compliance.**

- **On every PR, on the emulators:** the stack and plan rules cover the
  cloud-side items (sections 2 and 5, and the node settings in the plan);
  Gatekeeper's deny tests and audit cover section 4 in the k3s clusters.
- **Node items rest on the provider.** On the serverless platforms the
  customer can't inspect node configuration: a node scan such as
  kube-bench needs privileged, host-level access that Autopilot refuses
  and that the platforms don't support. The worker node items are
  therefore `provider` items, and the adopter's evidence is the provider's
  documentation of its node configuration, together with Gatekeeper's
  audit report for section 4. Whether AWS, Microsoft and Google each
  publish such a statement for Auto Mode, AKS Automatic and Autopilot is
  unverified (a first-deployment check, D12); where one doesn't, the item
  is an `adopter` item that cites the provider's shared-responsibility
  documentation, and the auditor decides. kube-bench has no profile for these
  benchmarks yet; CIS-CAT Pro, for adopters with a CIS SecureSuite
  membership, is the scanner to check first.
- The cloud providers' own tools (GKE security posture and compliance
  dashboard, Microsoft Defender for Cloud, AWS Security Hub) are optional
  extras for adopters; the catalog doesn't depend on them.

### D14. No public interfaces

**Nothing the catalog creates accepts inbound connections from the
internet** (requirement 11). This isn't a profile or an input: no stack can
turn it off. A team that needs something public builds it outside the
catalog's clusters, in a fork (D1) or in its own stacks.

- **The cluster API is private only.** There is no input for a public
  endpoint or allowed CIDRs.
  - EKS: public endpoint access off, private access on.
  - AKS Automatic: a private cluster, with the API server VNet integration
    it already uses (D11).
  - GKE Autopilot: the private endpoint, with the DNS-based endpoint off.
    That endpoint is IAM-gated but reachable from the internet, so it
    counts as public.

  The API is reached from inside the network: the adopter's self-hosted
  runner, bastion or VPN. `az aks command invoke` is allowed, because it
  goes through Azure's management API with Entra ID authentication and the
  cluster exposes no endpoint for it.
- **Workloads are exposed through internal Gateways only,** using the
  Kubernetes Gateway API on every cloud, so workloads write the same
  `HTTPRoute`s everywhere (D3). Upstream ingress-nginx is retired and AKS's
  managed NGINX has moved to the Gateway API, so the catalog doesn't use
  `Ingress`. A `k8s/gateway` helmfile component creates each cluster's
  internal Gateway, and workloads only attach routes to it:
  - EKS Auto Mode: its Gateway API support (`eks.amazonaws.com/gateway-alb`
    for HTTP, NLB for TCP, since the 2026-10-26 release), internal scheme;
  - AKS Automatic: application routing's Gateway API implementation (the
    `approuting-istio` class, the default for new Automatic clusters from
    AKS 1.36), on an internal load balancer;
  - GKE Autopilot: the `gke-l7-rilb` class, the regional internal
    Application Load Balancer.
- **TLS on the internal Gateways** uses the cloud's certificate service, so
  private keys never sit in the cluster: ACM, Key Vault (synced by the
  application routing operator) or Certificate Manager. Whether the
  certificates come from a public or a private CA is the adopter's choice.
  Listeners require TLS 1.2 or later. Encrypting traffic between services
  (mTLS or a service mesh) is the adopter's; inside the cluster the
  controls are default-deny network policies and namespace isolation (D6).
- **Internet exposure is out of scope.** An adopter who needs it puts an
  edge in front of the internal Gateway, outside the catalog's clusters: a
  CDN, WAF or API gateway reaching it over private connectivity (AWS
  PrivateLink, Azure Private Link Service, GCP Private Service Connect).
  The WAF and any public certificate belong to that edge.
- **Nodes have no public IPs,** and node subnets are private (D11).
- **Outbound NAT keeps its public IPs.** A NAT gateway accepts no inbound
  connections, so it is not an interface; it is how private clusters reach
  registries and cloud APIs that have no private endpoint (D9, D11).
- **Storage and secret stores block public access.** S3 Block Public
  Access on every bucket, no `allUsers` or `allAuthenticatedUsers` on GCS,
  and blob public access off on Azure. Resources with a network setting
  (Azure Storage, Key Vault) turn public network access off and use private
  endpoints (D11), so the adopter's pipeline must run inside the network to
  reach Azure state and Key Vault. S3 and GCS stay reachable through their
  IAM-gated cloud APIs; they aren't restricted to VPC endpoints.
- **Enforced at two layers:**
  - **Plan rules** fail a public cluster endpoint, GKE's DNS-based
    endpoint, an internet-facing ALB or NLB, a public load balancer
    frontend, GKE's external Gateway classes, a public IP on anything but
    a NAT gateway, storage or Key Vault public access, and a Gateway
    listener without TLS 1.2 or later.
  - **Gatekeeper** denies `Ingress` objects, `LoadBalancer` Services
    (Gateways create their own), `NodePort` Services, Gateways outside the
    catalog's namespace, and routes that attach to anything else.
- **Two parts are unconfirmed** (AWS and Microsoft documentation, checked
  2026-12-15) and are checked in PRs 3 and 5 before the components rely on
  them: attaching an ACM certificate to an Auto Mode Gateway listener, with
  the documented Ingress path (`IngressClassParams.certificateARNs`) as an
  exception if it isn't supported; and Key Vault certificate sync on the
  Azure Gateway path.
- **CI proves the rules, not the load balancers.** The emulators run k3s
  with no cloud load balancers, so CI tests the plan rules and the
  Gatekeeper denials (D7).

### D15. Monitoring, threat detection, audit-log export and evidence

**Monitoring uses each cloud's managed Prometheus,** with no self-hosted
Prometheus or Alertmanager in the clusters (Amazon, Microsoft and Google
documentation, checked 2026-12-15):

- **EKS:** Amazon Managed Service for Prometheus with its agentless managed
  scraper, which needs the private endpoint the cluster already has (D14)
  and gets access through an access entry. Alert rules are rule groups in
  the workspace, routed by its Alertmanager. A workspace with a
  customer-managed key can't use managed scrapers, so the metrics workspace
  uses an AWS-owned key; D13's customer-key rule covers Secrets, disks and
  backups, not metrics.
- **AKS Automatic:** managed Prometheus and Container Insights, which
  Automatic turns on by default. Alert rules are Azure Monitor Prometheus
  rule groups, routed through an action group.
- **GKE Autopilot:** Managed Service for Prometheus, which Autopilot runs
  by default and can't turn off. Alert rules are `Rules` resources,
  alerting through Cloud Monitoring.

The catalog ships a baseline of alerts, all routed to the stack's
`alert_destination` (D3), which the adopter owns:

- backups that fail or don't complete in time, and an unavailable backup
  location (D12);
- use of the break-glass group (D13);
- Gatekeeper audit violations (D6), and Ratify failing to answer (D16);
- Gateway certificates close to expiry (D14);
- Gatekeeper webhook errors (D6);
- a catalog key scheduled for deletion or disabled (D13). This one is
  raised cloud-side from the key service's audit events, not from
  Prometheus: an EventBridge rule on AWS, a log alert on Key Vault's audit
  logs on Azure, and a log-based alert on GCP;
- namespace quotas close to their limits (D6);
- the API server reporting errors.

**Threat detection is the adopter's, and SOC 2 stacks must name it.**
GuardDuty Runtime Monitoring (which supports EKS Auto Mode), Microsoft
Defender for Containers and Security Command Center's Container Threat
Detection (Premium or Enterprise, Autopilot 1.28 or later) are each turned
on for a whole account, subscription or organization, usually by a security
team acting as delegated administrator. A cluster catalog doesn't turn on
organization-wide services. Instead:

- the cluster components work alongside each service's agent, and the
  agents' namespaces get the Pod Security and Gatekeeper exemptions they
  need, each an entry in `compliance/exceptions.yaml` like Velero's (D6);
- the `soc2` profile requires `threat_detection` (D3) to name the service
  in use, and a stack rule fails a SOC 2 stack that leaves it empty;
- whether the Defender sensor runs on AKS Automatic is a first-deployment
  check (D12), since Microsoft's documentation covers AKS but not
  Automatic by name.

**Image vulnerability scanning is the adopter's, and SOC 2 stacks must name
it.** Trivy scans the catalog's own images (D10). The adopter's images live
in its registries, whose scanning (Amazon Inspector for ECR, Defender for
Containers for ACR, Artifact Analysis for Artifact Registry) is turned on
for a registry or an organization, like threat detection. The `soc2`
profile requires `image_scanning` (D3) to name the scanner, and a stack
rule fails a SOC 2 stack that leaves it empty. This is CIS Level 1 item 5.1
on all three benchmarks too (D13).

**Application logs are the adopter's.** Container logs can hold
confidential data (C1), and the defaults differ: AKS Automatic sends them
to Container Insights, GKE to Cloud Logging, and EKS Auto Mode collects
none until a log agent is added. The adopter guide lists each cloud's
default; where they go, their retention and their encryption are the
adopter's. Control-plane audit logs are the catalog's (D13 and below).

**Audit logs are exported outside the cluster's account.** On SOC 2 stacks,
`audit_log_export` (D3) names a destination in another account, subscription
or project that the adopter controls and its SIEM reads, so someone with
control of the cluster's account can't erase the trail:

- **AWS:** a CloudWatch Logs subscription filter to a destination in the
  adopter's log-archive account;
- **Azure:** a diagnostic setting sending `kube-audit` and
  `kube-audit-admin` to a Log Analytics workspace or storage account in
  another subscription;
- **GCP:** a log sink to a bucket in another project.

These are deliveries between cloud services, so they add no public
interface (D14). A stack rule requires the input on SOC 2 stacks, and a
plan rule checks that the subscription, diagnostic setting or sink exists.
Retention in the cluster's own account stays as D13 sets it.

**Compliance evidence is kept in write-once storage for the audit
period.** A SOC 2 Type II report covers a period, usually twelve months,
and the places controls report to don't keep results that long
(documentation checked 2026-12-15):

- Gatekeeper's audit results live only in each constraint's status. Its
  violation export (Dapr or a disk sidecar) and `--emit-audit-events` are
  alpha, the export can drop messages, and none of them can be set on AKS
  Automatic's managed Gatekeeper.
- Azure Policy doesn't document how long it keeps compliance history; its
  queries default to the last day.
- GitHub Actions keeps logs and artifacts 90 days by default, and at most
  90 days in a public repository.

So the catalog keeps its own evidence:

- **Admission denials come from the audit logs.** Kubernetes audit events
  record each request's response status at every level, so a webhook
  denial and its message are in the control-plane audit logs that D13
  keeps and this section exports. PR 6 confirms it on k3s with the API
  server's audit log turned on.
- **Audit violations come from a daily snapshot.** A `k8s/evidence`
  CronJob reads every constraint's status, with read-only access to the
  constraint resources (Gatekeeper's on EKS and GKE, the Azure Policy
  add-on's on AKS), and writes one JSON file a day. It works the same on
  all three clouds and uses no alpha feature. Gatekeeper's metrics still
  drive the alerts above; the snapshots are the record.
- **Deployment evidence comes from the adopter's pipeline.** The catalog
  ships a `make evidence` target that the pipeline calls after each apply.
  It uploads the stack and plan rules' OPA results as JSON, the plan's
  hash, the commit SHA and the approver (CC8.1).
- **Evidence goes to write-once storage.** A `<cloud>/evidence-storage`
  component creates a bucket per stack region, separate from the backup
  bucket. Evidence is written once and never rewritten, so it can take a
  *locked* retention, which Velero's bucket can't (D12): S3 Object Lock in
  compliance mode, a locked time-based immutability policy on Azure, and
  a locked bucket retention policy on GCS. A GCS retention policy applies
  to a whole bucket, which is why the evidence can't share the backup
  bucket. Retention equals `audit_log_retention_days` (D3, D13). The
  snapshot job's workload identity and the pipeline's identity can write
  objects but not delete them, and plan rules check the lock, the
  retention and the grants.
- **Evidence survives its key and its region.** Each evidence bucket is
  encrypted with a catalog customer-managed key under D13's rules
  (rotation, the longest deletion window, the deletion alert), so
  destroying a key can't erase it unnoticed. Like backups (D12), evidence
  is copied out of its region: S3 replication to a bucket in the other
  region that also has Object Lock in compliance mode, a dual-region GCS
  bucket with the same locked retention, and geo-redundant storage on
  Azure. Plan rules check the replica's lock as well as the source's.
- **The catalog's own CI runs aren't evidence.** They prove the catalog's
  code works, not the adopter's controls (as for restores, D12), so their
  90-day limit doesn't matter.
- **CI tests the storage on the emulators.** Floci refuses deletes under
  Object Lock in compliance mode and floci-gcp refuses overwrites under a
  bucket retention policy
  ([evidence](0001-evidence.md#immutability-with-velero-on-floci-2026-12-15),
  [evidence](0001-evidence.md#immutability-with-velero-on-floci-gcp-2026-12-15)),
  so the snapshot job's test writes there and checks that a delete fails.
  floci-az has no immutability policies
  ([floci-io/floci-az#988](https://github.com/floci-io/floci-az/issues/988)),
  so the Azure leg tests only the plan rule, as an exception with an
  expiry.

`docs/compliance.md` lists the evidence source of each control, and the
adopter guide says where an auditor finds it.

**Incident response stays the adopter's.** The catalog supplies what it
needs: the alerts, the exported audit trail, the break-glass procedure and
the restore runbooks (D12). Evaluating, responding to and recovering from
incidents (CC7.3–CC7.5) is the adopter's process.

**CI proves the rules and the wiring, not the services.** The emulators run
k3s with no managed Prometheus or threat detection, so CI tests the plan
and stack rules, and runs the alert rules through `promtool` unit tests.

### D16. Image signing and digest pinning

**One verifier on all three clouds: Ratify behind Gatekeeper.** None of the
platforms offers a native check that blocks unsigned images and fits the
single constraint library (D6). Each cloud's documentation was checked on
2026-12-15:

- **EKS** has no built-in image signature check.
- **AKS Image Integrity** is a preview, audit-only, and supports only
  Notation signatures. Microsoft says it isn't for production and will
  change at general availability. Microsoft also documents Ratify with a
  custom Azure Policy definition whose effect is `deny`.
- **GKE Binary Authorization's** Sigstore check runs as continuous
  validation. That logs non-conforming Pods after they are deployed, and it
  works only with Artifact Registry.

Ratify is a CNCF sandbox project that serves Gatekeeper as an external data
provider, and it verifies both cosign (Sigstore) and Notation signatures.
Gatekeeper's documentation lists it as a community provider. The catalog
installs Ratify through a helmfile component, `k8s/ratify`, in
`gatekeeper-system`. A catalog constraint asks Ratify about every
container, init container and ephemeral container image:

- **EKS and GKE** use the catalog's own Gatekeeper.
- **AKS Automatic** uses Ratify with the Azure Policy add-on's Gatekeeper,
  through a custom Azure Policy definition with effect `deny`. That is the
  same delivery path as the rest of the library (D6). The audit-only Image
  Integrity preview isn't used.
- **GKE Binary Authorization** is optional on GKE, as a second, post-deploy
  signal for adopters who use Artifact Registry. It isn't the enforcement
  point.

The pin stays on Ratify's 1.x chart (1.4.7, October 2026). The 2.0
Gatekeeper-provider chart is still a beta (2.0.0-beta.3), and `upstream-drift`
tracks it until a stable 2.0 is released. Moving to it is its own PR (D5).

**Rules on SOC 2 stacks** (enforcement is `deny`; elsewhere it is `warn`,
as in D6):

- **Images are referenced by digest.** The gatekeeper-library
  `K8sImageDigests` constraint denies a tag-only reference, because a tag
  can be moved to another image and a digest can't. The catalog's wrapper
  charts (D10) pin their images by digest for the same reason.
- **Images must be signed by a key the stack trusts.** `image_signing` (D3)
  lists the verifiers (`cosign`, `notation` or both) and, for each, the
  public keys or certificates, held in a ConfigMap, never a private key. A
  stack rule fails a SOC 2 stack whose `image_signing` is empty.
- **The adopter signs its own images.** Its CI signs every image after the
  build with a key in the cloud's key service: AWS Signer or a KMS key, Key
  Vault, or Cloud KMS. Signing, key custody and who may sign are the
  adopter's; the adopter guide shows the three setups.
- **Catalog and platform images are trusted by digest.** The images the
  catalog's components deploy (Gatekeeper, Ratify, Velero and its plugins,
  External Secrets Operator) are listed by digest in
  `compliance/trusted-images.yaml`. Where upstream publishes a signature,
  CI verifies it with `cosign` or `notation` before a digest is added. Where
  it doesn't, the digest is reviewed in the bump PR. An adopter who mirrors
  them may instead re-sign them with its own key. The platforms' own system
  namespaces (`kube-system` and the platform agents' namespaces) are
  excluded, because the provider manages those images.
- **If Ratify can't answer, the image is denied.** On SOC 2 stacks the
  constraint fails closed. Ratify therefore runs with at least two replicas
  spread across zones, a PodDisruptionBudget and its verification cache.
  `gatekeeper-system` and `kube-system` are excluded so that the verifier
  can always restart. A failing verifier is a baseline alert (D15).

**Public registries stay allowed, and integrity doesn't depend on where an
image is pulled from.** Clusters pull over NAT from the registries in the
allowed-registries list (D6), outbound only, so D14's rule against public
interfaces holds. Requiring the pull-through cache on SOC 2 stacks would
contradict D9, since the cache needs a credential the catalog can't create.
The digest and signature rules give the same assurance whether or not the
cache is on. An adopter who wants no public registry at all lists only its
private registry or the cache endpoint in the allowed registries. The
existing constraint then enforces it with no catalog change.

**CI proves verification on the emulators.** The in-cluster tests (PR 6)
push a test image to a local OCI registry container, sign it with a
throwaway key using `cosign` and `notation`, and check on each emulator's k3s
cluster that:

- the signed digest is admitted;
- an unsigned image, a tag-only reference and an image signed by an
  untrusted key are each denied;
- an image is denied while Ratify is unavailable.

The registry image is pinned in `ci/emulators.compose.yaml` and preloaded
for the no-internet job (D7). A verifier the registry can't serve is an
emulator gap with an expiry. The AKS Azure Policy path can't run on
floci-az (D6), so it is a first-deployment check (D12), and so is Ratify's
high-availability setup on each serverless platform.

## Consequences

### Positive

- No inherited architecture. No `account-map`, role assumption or remote-state
  coupling, so the sandbox on-ramp needs no provider-swap overlay.
- One input interface for all three clusters. DRY needs no templating layer,
  and policies check one set of names.
- Security controls live in code we read, test and map. Gaps like the default
  security group get closed in our own components.
- Plan policies match typed, stable resource shapes.
- Both engines are proven on every PR. OpenTofu gets a real version pin for the
  first time.
- Provider upgrades happen on our schedule, without overriding upstream
  metadata.
- Adopters take only the clouds they use, and their CI tests only those.
- A zone failure is survivable by default, and regional recovery is a tested
  apply plus restore, the same on every cloud.
- No nodes to size, patch or upgrade: the platforms own them, and the
  catalog's components carry no node configuration.
- Every setting CIS Level 1 needs is a component input, so adopters
  audited against CIS turn it on without forking component code, and the
  catalog itself needs no CIS account.
- One signature check on all three clouds, enforced at admission, with the
  same tests on every emulator (D16).

### Negative / risks

- **We own every line, and every bug.** Upstream modules carry years of fixes
  for edge cases; ours start from zero. The tests, the plan policy and the
  emulator apply mitigate this, but they don't remove it.
- **More code to build before the first cluster ships,** especially three
  networks and three clusters.
- **Provider and cloud changes are now our work.** New EKS, AKS or GKE
  features, deprecations and provider majors all need us to act.
- **Two models coexist** (owned and legacy vendored) until ADR 0002 resolves
  the Organization tier.
- **One constraint library, two delivery paths.** Gatekeeper on EKS and GKE
  and Azure Policy on AKS (D6) must both be built and tested, and GKE gives
  up Policy Controller's dashboard. AKS still reports in the Azure portal.
- The CI matrix roughly doubles CI time, and emulator apply adds more.
- **Emulator fidelity is the ceiling on what CI/CD proves.** A release is
  tested end to end only against emulators. Real-cloud behavior, such as IAM
  evaluation, quotas, managed add-on versions, and API features the emulators
  don't implement, is proven only when adopters deploy. Emulator gaps
  surface as exceptions, and may need fixes upstream in the Floci projects
  before a control can be tested.
- **CVE detection is partial for IaC dependencies.** No advisory
  feed exists for providers, images or charts, so remediation depends on
  daily version updates plus Trivy detection, not on CVE-triggered PRs. Fixes
  that need code changes, not version bumps, still need a person.
- **Remediation is only as fast as review.** Daily Dependabot PRs plus their
  Release PRs need a maintainer's attention, and a security fix waits on a
  person. Grouping updates per ecosystem and the `security` label keep the
  queue manageable, but it's an ongoing cost.
- **Serverless limits what runs.** The platforms refuse privileged and
  host-level workloads by default, so security agents need per-platform
  exemptions, and on Autopilot an organization administrator's approval.
  Velero avoids this with its data mover, but its pods still run as root
  (D6, D12). Customer-managed nodes are fork territory.
- **The emulators don't model the serverless platforms.** CI reproduces
  their admission rules with Gatekeeper constraints (D7), but node
  behavior, scaling and AKS Automatic's Azure Policy are proven only in
  adopters' clouds.
- **AKS uses azapi for one resource** until azurerm supports AKS
  Automatic, so its plan rules read a generic `body` (D2, D6).
- **HA costs money even when idle:** a NAT gateway per zone on AWS, AKS
  Automatic's tier, the GKE regional cluster fee, Auto Mode's management
  fee per node,
  replicated and locked buckets, and VPC endpoints. The `minimal` profile
  exists for sandboxes, but SOC 2 stacks pay the full cost.
- **Forks carry merge work.** The path split (D1) keeps upstream releases
  conflict-free only while adopters stay out of upstream-owned files.
- **Recovery takes as long as a rebuild and a restore,** likely hours.
  Adopters with tighter targets build regional failover in a fork (D1,
  D12).
- **CIS is left to adopters.** An adopter audited against CIS builds and
  maintains its own mapping, which needs a CIS account, and its own
  evidence. kube-bench has no profile for the EKS Auto Mode, AKS Automatic
  or GKE Autopilot benchmarks, so scanned evidence needs CIS-CAT Pro.
- **Node-level CIS items rest on the providers' statements.** Neither the
  emulators nor the adopter can scan serverless nodes.
- **Some Level 1 items are judgment calls** (minimizing access to Secrets,
  wildcard roles). The catalog reports them; the adopter decides.
- **SOC 2 is mostly the adopter's.** The scope table (D6) marks most
  criteria `shared` or `adopter`, so the catalog shortens an audit but
  doesn't pass one.
- **The no-internet CI job needs an image list per k3s release** (D7). A
  k3s bump that needs a new system image fails until the list is updated.
- **Nothing is public, so adopters need network access.** Pipelines run
  from inside the network to reach the cluster API, Azure state and Key
  Vault, and anything internet-facing needs an edge the adopter builds
  (D14).
- **Threat detection and image scanning depend on the adopter.** The
  catalog can require a SOC 2 stack to name a service, not prove the
  service is on (D15).
- **AWS metrics use an AWS-owned key,** because managed Prometheus
  scrapers refuse a customer-managed one (D15).
- **Disk keys are fixed at creation on AKS and GKE.** Changing a cluster's
  disk key there means rebuilding the cluster and restoring it (D12).
- **Fail-closed admission trades availability for enforcement.** On SOC 2
  stacks a Gatekeeper or Ratify outage blocks new pods outside the excluded
  namespaces, and AKS Automatic's managed Gatekeeper may still fail open
  (D6, D16).
- **Locked evidence can't be removed early.** The evidence buckets'
  locks can't be shortened or lifted, so evidence written by mistake, and
  its storage cost, stay until retention ends (D15).
- **Purge protection is permanent.** A Key Vault with purge protection
  can't be purged before its retention ends, so a mistaken vault or key
  occupies its name for up to 90 days (D13).
- **Rotated keys keep their old versions.** Data encrypted under an earlier
  version stays readable only while that version is enabled, so versions
  are destroyed by a reviewed step, never automatically (D13).
- **Tools Dependabot can't see wait on a person.** CLI and Atmos bumps
  arrive as `upstream-drift` issues, not PRs (D5, D10).
- **Ratify is a CNCF sandbox project on the admission path.** Because the
  signature check fails closed, a Ratify outage blocks new pods outside the
  excluded namespaces, and the 2.0 rewrite is still in beta (D16).
- **Digest pinning adds bump work.** Every catalog image change updates
  `compliance/trusted-images.yaml`, and adopters must deploy by digest
  (D16).
- Without the opt-in cache, clusters pull straight from upstream registries.
  They are exposed to upstream rate limits and outages, and private clusters
  need egress to those registries.

## Alternatives considered

- **Keep vendoring upstream components** (this ADR's first draft). Rejected:
  it inherits the upstream architecture (`account-map`, remote state,
  `null-label`), upstream version caps and opaque resource shapes (azapi). It
  also leaves us testing code we don't own.
- **Own root modules that wrap community child modules**
  (`terraform-aws-modules/eks`, AVM, `terraform-google-modules`). Rejected as
  the default: the child modules still carry their own decisions, version caps
  and bugs. It stays available per module through an ADR (D2).
- **Fork the upstream components.** Rejected: it combines owning the code with
  carrying someone else's architecture and merge burden.
- **Pin to AWS provider v5 to avoid the upgrade.** Rejected: v5 is old
  (requirement 5).
- **Kyverno instead of OPA Gatekeeper.** Rejected: OPA is a requirement, and
  Rego can then be shared across all three layers.
- **Managed policy add-ons (AKS Azure Policy, GKE Policy Controller).**
  Rejected because they split the policy library. EKS has no equivalent.
- **Each cloud's native image signing** (AKS Image Integrity, GKE Binary
  Authorization). Rejected as the enforcement point. Image Integrity is an
  audit-only preview, Binary Authorization's Sigstore check runs after
  deploy and needs Artifact Registry, and EKS has neither (D16).
- **Sigstore's policy-controller.** Rejected because it is a second
  admission webhook with its own policy language, outside the OPA library,
  and it verifies only Sigstore signatures (D16).
- **Terraform only.** Rejected by requirement 4.
- **Fork-only or vendor-only adoption.** Rejected by requirement 8. Forking
  suits teams that want the whole IDP, policies and CI included; vendoring
  suits teams with an existing Atmos repo. Supporting both costs only the
  path split in D1.
- **Each cloud's native cluster backup** (AWS Backup for EKS, Azure Backup
  for AKS, Backup for GKE). Rejected as the default for the same reason as
  managed policy add-ons: three tools and three restore procedures. An
  adopter can still use them alongside Velero.
- **Cross-cloud DR** (fail over from one cloud to another). Rejected: it
  forces every adopter onto two clouds, and requirement 8 lets them choose
  one.
- **Regional failover in the catalog** (a warm standby mode, a DNS
  failover component, active-active across regions, catalog RTO and RPO
  targets). Rejected and left to forks (D1). Each depends on the
  applications' data replication and the adopter's targets, which the
  catalog doesn't own. Under D14 failover would also use private DNS, and
  Azure has no health-checked failover for private records: Traffic
  Manager can't probe private addresses, and Front Door is a public edge
  (checked 2026-12-15).
- **Per-pod serverless (EKS on Fargate, AKS virtual nodes).** Rejected:
  neither enforces Kubernetes network policies, neither runs DaemonSets
  (so no Velero node agent), Fargate has no EKS Pod Identity, and AKS
  virtual nodes still need a regular node pool and support no persistent
  volumes.
- **Customer-managed node groups and node pools.** Rejected for the
  catalog by requirement 10; forks add them (D1).
- **Live-account CI/CD, alone or alongside emulators** (OIDC into sandbox
  accounts). Rejected by requirement 6: it brings credentials, trust policies
  and cloud cost into the repo, and a public catalog can't safely hold them.

## Implementation plan (one PR each)

1. **Foundations** (`refactor!`):
   - the new layout;
   - the `versions.tf` + `opentofu.tofu` convention and its lint;
   - Dependabot configuration, branch protection (required checks plus one
     approval) and the scanners (D10);
   - immutable releases turned on, before the first release (D8);
   - every workflow action pinned by commit SHA, the SHA-pinning setting
     turned on, top-level `permissions:` in every workflow, and the
     matching `ci/workflows.rego` checks (D7);
   - emulator images pinned by digest (D7);
   - the engine matrix in `validate` (fmt, validate, test, tflint);
   - the `ci/workflows.rego` no-live-accounts rule, with its tests;
   - legacy components raised to AWS `~> 6.75` through their override files;
   - the provider-currency check in `upstream-drift`;
   - the engines moved to their latest stable patches, with the
     `versions.tf`/`opentofu.tofu` checks and the mocked test rerun on them
     (D4, D5);
   - every CLI pinned in `.tool-versions` and installed by the Atmos
     toolchain, with each checked against the Aqua registry, and
     `upstream-drift` watching every pin and Atmos releases (D5);
   - the Atmos version floor in `atmos.yaml`, set from Atmos's changelog,
     and the CI leg that validates and plans on it (D5);
   - the `account-map` `included_paths` fix.
2. **Policy scaffolding:** `schemas.opa` in `atmos.yaml`, the control catalog,
   the exceptions file, stack-layer Rego with `opa test`, the shared-interface
   lint, and the matrix generator. Also the optional `cis-level1` mixin,
   the CIS mapping schema, and the mapping check with its fixture (D13).
3. **AWS:** `aws/tfstate-backend`, `aws/network` (D11) and `aws/eks`, with
   tests, plan rules, the `standard`/`minimal` profiles and a Floci plan/apply
   on both engines. `aws/eks` creates an Auto Mode cluster and its IAM OIDC
   provider; the `k8s/eks-auto-mode` component sets up its NodeClass, NodePools
   and network policy (D2, D6). Also the CI state backend on Floci and the
   no-internet setup with its preload list (D7). `aws/tfstate-backend` uses S3
   native locking (`use_lockfile`) and creates no DynamoDB table: native locking
   passed on Floci under both engines, and both engines support it. Also the
   Kubernetes version rule and `compliance/k8s-support.yaml` (D5), and the D13
   cluster settings and plan rules for EKS, and the D15 inputs, export and
   plan rules. Also the `snapshot-controller` add-on and the Auto Mode
   VolumeSnapshotClass (D2), the optional `egress.next_hop` (D11), and the
   key deletion windows, the key-deletion alert and cluster deletion
   protection (D13).
4. **GCP:** `gcp/tfstate-backend`, `gcp/network` and an Autopilot `gcp/gke`
   on floci-gcp,
   with the D13 settings and plan rules for GKE, and D15's, and
   `egress.next_hop` (D11).
5. **Azure:** `azure/tfstate-backend`, `azure/network` and an AKS Automatic
   `azure/aks` (azapi for the cluster, D2) on floci-az, with the read-back check
   for the properties floci-az keeps, after checking a StandardV2 NAT gateway
   with AKS Automatic (D11). floci-az doesn't emulate `natGateways` today
   ([floci-io/floci-az#985](https://github.com/floci-io/floci-az/issues/985)),
   so either the emulator gains it first or the NAT gateway is an expiring
   exception in the Azure emulator leg. The D13 settings and plan rules for AKS,
   and D15's, including Key Vault purge protection, and `egress.next_hop`
   (D11).
6. **Gatekeeper and namespaces:** the Gatekeeper helmfile component for EKS
   and GKE and the Azure Policy custom definitions for AKS, the platform
   parity constraints for the emulators (D7), the
   constraint library (Pod Security labels, RBAC, pods, default-deny network
   policy, the namespace-origin, route-hostname and StorageClass rules,
   and the
   `velero` exemption), the `k8s/namespaces` component with quotas and
   limit ranges, the `k8s/gateway` component with the D14 Gatekeeper rules,
   the baseline alert rules with their `promtool` tests and per-cloud
   delivery (D15), the agent exemptions for threat detection (D15),
   the `k8s/evidence` snapshot job, `<cloud>/evidence-storage`, the
   `make evidence` target, and the check that audit logs record
   admission denials (D15),
   the `k8s/ratify` component, the digest and signature constraints with
   their Azure Policy definitions, `compliance/trusted-images.yaml` and the
   signing tests on all three emulators (D16),
   the External
   Secrets Operator components, in-cluster deny tests on all three
   emulators (D13).
7. **Opt-in pull-through cache** (D9) on all three clouds, with its validation,
   stack rules and the plan-only CI fixture.
8. **DR:** `<cloud>/backup-storage` (protection, lifecycle and replica
   settings, the GCP lien, Velero's cloud identity and grant), the Velero
   helmfile component (workload identity, the repository-password secret
   through External Secrets Operator, alert rules, the CSI snapshot data
   mover with the node agent's `hostPath` off, the `baseline` namespace
   and its exclusions, and a VolumeSnapshotClass per cloud), the CSI
   hostpath driver trial on k3s, the restore drill script and
   the first-deployment checks list, the HA/DR policy
   rules, the restore runbooks and their recovery scripts, and the emulator
   test (D12): backup, restore, delete, Kopia maintenance and recovery, with
   the emulator settings in `docs/disaster-recovery.md` (TLS, IAM
   enforcement, DNS overrides).
9. **Release gate:** the end-to-end emulator run on Release PRs, with the
   cloud set derived from the deploy stacks, both engines.
10. **Adoption:** the fork/vendor path split and its lint, the
    `live-deploy-workflows.yaml` allowance, and the adopter guide: both
    adoption modes and how to pick clouds (D1), the first-deployment checks
    (D12), the options for reaching a private API, and turning on CIS
    Level 1 and building the mapping (D13). The DR and CIS notes link to it.
11. **Docs:** `docs/compliance.md` matrix, the README and `CLAUDE.md` rewrite
   for the new model, and the migration guide.

## Open questions

Each question says when it must be settled: before a PR in the
implementation plan, or deferred to a later ADR. This ADR can be accepted
once every "before PR" question is decided or explicitly deferred.

- **Organization tier (ADR 0002):** *Deferred to ADR 0002.* Rewrite
  `organization`, `organizational-unit`, `account` and `account-map` as owned
  components, or retire them and leave account structure to adopters?
- **Foundation tiers on Azure and GCP:** *Deferred to a later ADR.* A follow-up
  ADR, or an adopter concern?
- **azurerm and AKS Automatic:** *Deferred; tracking only.* When azurerm
  supports the Automatic SKU, `azure/aks` moves off azapi (D2). Track it in
  `upstream-drift`?
