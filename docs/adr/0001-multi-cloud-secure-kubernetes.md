# ADR 0001: Multi-cloud secure Kubernetes on catalog-owned IaC, Atmos-driven, with OPA-enforced SOC 2 controls and optional CIS Level 1

- **Status:** Accepted (2026-12-16)
- **Date:** 2026-12-14 (updated 2026-12-16)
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
    connections from the internet: not the cluster API and not workloads.
    Storage never allows anonymous access, and is reachable only from the
    network wherever the cloud can do that without an organization-level
    resource. Anything public is built outside the catalog's clusters
    (D14).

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
  handled by the vendored VPC.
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
`compliance/controls.yaml`, `compliance/exceptions.yaml`,
`compliance/trusted-images.yaml`, `compliance/k8s-support.yaml`,
`compliance/cis/schema.json` and its own workflows. Adopters put their
changes in paths the catalog never writes to: `stacks/deploy/<adopter>/`,
`compliance/exceptions.d/<adopter>.yaml`, `compliance/cis.d/<adopter>/`
(their CIS mapping, D13), `.github/live-deploy-workflows.yaml` (their
deploy workflows, D7; the catalog ships it empty and never changes it) and
workflows of their own. A fork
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
| Azure | `azure/tfstate-backend` (Storage) | `azure/network`: VNet, subnets, zone-redundant StandardV2 NAT gateway, private endpoints, virtual network flow logs (Azure has refused new NSG flow logs since 2025-06-30 and retires them on 2027-09-30; Microsoft's Network Watcher docs, checked 2026-12-16) | `azure/aks`: **AKS Automatic** cluster (custom virtual network, API server virtual network integration), Entra ID with Azure RBAC, local accounts off, OIDC issuer and workload identity, Key Vault KMS, diagnostic logs |
| GCP | `gcp/tfstate-backend` (GCS) | `gcp/network`: VPC, regional subnets with secondary ranges, Cloud NAT, Private Google Access, flow logs | `gcp/gke`: regional **GKE Autopilot** cluster, private nodes, Workload Identity, Cloud KMS database encryption, logging |

Each cloud also gets a `<cloud>/backup-storage` component for cluster backups
(D12). Networking and HA details are in D11 and D12.

**EKS Auto Mode's Kubernetes-side settings are a component too.** Some of
Auto Mode's configuration lives in Kubernetes objects, not in
`aws_eks_cluster`: the NodeClass that chooses the network's private subnets
and security groups and turns on network policy enforcement and its event
logs, the NodePools that use it, and the setting that turns on Auto Mode's
network policy controller (the `amazon-vpc-cni` ConfigMap in `kube-system`
with `enable-network-policy-controller: "true"`; AWS's Auto Mode network
policy guide, checked 2026-12-16). A `k8s/eks-auto-mode` helmfile component creates
them from stack config, and `aws/eks` exposes the outputs they need. The
exact objects are confirmed against AWS's documentation in PR 3. Auto Mode
also has no CSI snapshot controller (AWS's Auto Mode storage guide, checked
2026-12-15), which Velero's data mover needs (D12). It is installed after
`k8s/eks-auto-mode` has created the node pools, not by `aws/eks` (amended
2026-12-18, PR 3c): the controller is a Deployment, and the cluster has no
nodes until then, so an EKS add-on would have nowhere to run and the apply
would wait for it until it timed out. PR 3d decides how: the
`snapshot-controller` EKS add-on, which supports Auto Mode, or its chart.
`k8s/eks-auto-mode` also creates a VolumeSnapshotClass for the Auto Mode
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
  `tfstate-backend`) become **legacy**. They keep override-file version pins, which
  Atmos writes from stack configuration (`stacks/catalog/versions/legacy.yaml`), with AWS raised to the latest stable major (D5); whether
  existing deployments plan cleanly on it is checked in PR 1 (D8). Their
  upstream tags are frozen: a tag changes only for a security fix, or if the
  component stops working on the pinned engines or provider. Following
  upstream's releases would mean adopting its newest design decisions in code
  this ADR replaces. `upstream-drift` lists newer tags without counting them
  as drift, so nothing alerts on an upstream security fix in them. New
  components never depend on them. [ADR 0002](0002-retire-organization-tier.md)
  retires the Organization tier (`organization`, `organizational-unit`,
  `account`, `account-map`).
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
  versioned, encrypted with a customer-managed key and readable only by
  the deploy identity and break-glass, whoever owns it; secret values
  never go into it (D17).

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
        audit_log_retention_days: 365   # D17
        kms_rotation_days: 365          # D17
        disk_encryption_cmk: true       # D17: node disks and volumes
        deletion_protection: true       # D17: cluster and keys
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
inputs. Each cluster component declares the shared inputs in
`variables.shared.tf`, an exact copy of
`components/terraform/test/cluster-interface/variables.shared.tf`, and a CI
lint compares them, so names, types and defaults can't differ.
`<cloud>/backup-storage` and `<cloud>/tfstate-backend` take
`kms_rotation_days` too, under the same rule.
That fixture's test checks that the defaults match `baseline.yaml`, on both
engines.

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
  OpenTofu 1.13.9 is rejected by `opentofu.tofu`'s `~> 1.12.0` (today's pin;
  PR 1 moves it to 1.13, D5), and that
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
  - Trailing behind is allowed only through an exceptions entry with an
    owner and an expiry: in `compliance/exceptions.yaml` for the catalog's
    pins, in `compliance/exceptions.d/<adopter>.yaml` for a fork's (D1).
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
  `promtool`, `gator`, `cosign` and `notation`.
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
  `atmos describe stacks`, `ATMOS_COMPONENTS_TERRAFORM_COMMAND`, and
  emulator components (`atmos emulator`) bound to 127.0.0.1. PR 1 set it
  to 1.235.0, the first release whose emulator components accept an
  `IP:port` host binding
  ([evidence](0001-evidence.md#emulators-run-by-atmos-2026-12-17)). CI runs `atmos validate stacks` and one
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

SOC 2 is a set of criteria, not a technical benchmark. Each rule cites, in
`# METADATA` `custom.controls`, the **SOC 2 criterion** (CC6.x, CC7.x, and
so on) and the **catalog control** it implements. `compliance/controls.yaml`
lists the controls, the criteria each supports and the CIS benchmark
section it addresses (D13), without CIS item numbers; every ID cited must
exist there, and a generated matrix in `docs/compliance.md` shows coverage
per cloud. The controls list is the configuration standard SOC 2's CC7.1
asks for, and the mapping is the catalog's own reading of the criteria,
which the adopter's auditor judges. The reasoning and per-cloud detail are
in [`docs/policy-and-tenancy.md`](../policy-and-tenancy.md).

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
| CC6.1: logical access, encryption at rest | catalog | workload identity, cloud-identity cluster access with local accounts off, private endpoints, customer-managed keys with rotation, and no secret values in Terraform state (D17); human sign-in, SSO and MFA are the adopter's identity provider's |
| CC6.2, CC6.3: granting, changing and removing access | shared | a namespace-scoped owner group per namespace (D6), the break-glass group and the break-glass alert (D13); group membership and access reviews are the adopter's |
| CC6.4, CC6.5: physical access, disposal of assets | adopter | nothing; the provider's report covers the data centers |
| CC6.6: boundary protection | catalog | no public interfaces (D14), private networking and endpoints, NAT, deny-all default security groups (D2, D11), default-deny network policies (below) |
| CC6.7: data in transit | shared | encrypted cloud APIs and backup traffic, and TLS on the internal Gateways (D14); encryption between services is the adopter's |
| CC6.8: unauthorized or malicious software | shared | allowed registries, digest-pinned images and signature verification (D16), Pod Security `restricted`, Gatekeeper; signing the adopter's images and protecting the signing keys are the adopter's |
| CC7.1: configuration and vulnerability detection | shared | the control list as the configuration standard, plan rules, Gatekeeper audit with daily evidence snapshots (D15), Dependabot and Trivy for the catalog's own images (D10); scanning the adopter's images is the adopter's, and SOC 2 stacks must name the scanner (D15) |
| CC7.2: monitoring for anomalies | shared | control-plane audit logs with retention (D17) and export outside the cluster's account, baseline alerts on each cloud's managed Prometheus, and room for the adopter's threat detection, which SOC 2 stacks must name (D15) |
| CC7.3–CC7.5: incident evaluation, response, recovery | shared | restore runbooks and scripts (D12); incident response is the adopter's |
| CC8.1: change management | shared | for the catalog's own changes, required checks, code owners on every file (for Dependabot and Release PRs; the maintainer's own PRs bypass them), a required AI review and the maintainer's logged bypass, since the catalog has one maintainer (D10), and releases (D8); for the adopter's deployments, the same stack and plan rules run in its pipeline, whose approvals are its own, and `atmos catalog evidence` keeps their results in write-once storage (D15) |
| CC9.1: business disruption | shared | HA by default, protected backups and a tested restore into a new cluster (D12); recovery targets, regional failover and continuity planning are the adopter's |
| CC9.2: vendors and partners | adopter | nothing |
| A1.1: capacity | shared | serverless compute the platform scales, and per-namespace quotas and limit ranges (D6); cloud quotas and capacity planning are the adopter's |
| A1.2: backup and recovery infrastructure | catalog | Velero, protected and replicated backup storage, surviving state (D12) |
| A1.3: recovery testing | shared | the restore drill script and the required schedule (D12); the adopter runs drills and keeps the records |
| C1.1, C1.2: protecting and disposing of confidential information | shared | encryption at rest, retention settings, and a decommissioning order that disposes of data by deleting its keys once retention ends (D12); the adopter classifies its data, sets retention and runs the decommissioning |
| Processing Integrity, Privacy | adopter | nothing; they depend on the applications |

`docs/compliance.md` refines this per control and per cloud.

| Layer | Tool | Checks | Runs |
|---|---|---|---|
| 1. Stack | Atmos `settings.validation` (`schema_type: opa`), from `stacks/mixins/policy.yaml` | secret values in any stack's configuration (D17), and the shared cluster inputs on stacks whose `settings.compliance` sets `soc2: true` | automatically before every plan and apply, and on every stack in CI (`atmos catalog policy`) |
| 2. Plan | `opa eval` on `<engine> show -json` | the resources the engine will actually create: endpoint access, encryption, logging, node security | emulator plan job, once per engine |
| 3. Runtime | OPA Gatekeeper + `gatekeeper-library` constraint templates, plus Pod Security Admission `restricted` | admission control and audit inside the cluster | in-cluster; CI on the emulators' k3s clusters |

Choices inside D6:

- **CI checks every stack itself.** `atmos validate stacks` doesn't run
  `settings.validation`, and a component can turn it off with
  `disabled: true` (both tested on Atmos 1.235.0 and 1.235.1, 2026-12-17).
  So `atmos catalog policy` evaluates the same rules on
  `atmos describe stacks`, and fails a component that isn't wired to them.
- **`settings.compliance` is a map, not a list.** Atmos replaces lists when
  it merges, so importing `soc2` and then `cis-level1` as list entries would
  silently drop `soc2`. A rule refuses a list.
- **One constraint library, delivered two ways.** Gatekeeper, installed by
  an Atmos helmfile component, on EKS and GKE; Azure Policy custom
  definitions on AKS Automatic, whose add-on already runs Gatekeeper. The
  Rego, constraints and tests are shared. Enforcement is `deny` on stacks
  with a compliance profile and `warn` elsewhere; rules that need other
  objects run in audit, and their results are evidence (D15). The
  helmfile delivery runs on every emulator's k3s cluster; the Azure Policy
  delivery (floci-az has no Azure Policy add-on) and Gatekeeper under
  Autopilot's restrictions (floci-gcp doesn't apply them) are
  first-deployment checks (D12).
- **Gatekeeper fails closed on SOC 2 stacks.** The chart defaults to
  `failurePolicy: Ignore`, so SOC 2 stacks set
  `validatingWebhookFailurePolicy: Fail`, with at least three replicas
  across zones and a PodDisruptionBudget. System and Gatekeeper namespaces
  are excluded so the cluster can recover, and webhook errors raise an
  alert (D15). AKS's managed Gatekeeper sets its own failure policy, a
  first-deployment check and, if it fails open, a stated limitation.
- **Plan rules match typed resources,** and the AKS cluster's `azapi` body
  at its pinned API version, with a test that fails if the version changes
  without the rules being reviewed (D2).
- **Image-source rules don't assume a cache.** The allowed registries come
  from stack config, with the cache only when D9 is on; whether an image
  can be trusted is D16's check.
- **Default-deny network policy (CC6.6).** Every workload namespace holds a
  default-deny policy for ingress and egress, plus a DNS rule, created by
  `k8s/namespaces`; the catalog's own namespaces (`gatekeeper-system`,
  `velero`, `external-secrets`, `compliance-evidence`) get only the allow
  rules they need. Each cluster component turns enforcement on, and every
  emulator enforces it too
  ([evidence](0001-evidence.md#network-policy-on-the-emulators-2026-12-15)).
- **Tenancy: one cluster per stack, soft isolation inside it.** A cluster
  never spans stages (CC8.1). Namespaces aren't a hard boundary, so
  untrusted tenants, different data classifications or separate audit
  scopes get separate stacks. Each namespace is declared once in the
  stack's `namespaces` map (D3) and gets:
  - an owner group with namespace-scoped access, and no cluster-wide
    operator role;
  - its own secrets identity: a namespaced `SecretStore` whose cloud
    identity reads only that namespace's secrets (an IRSA role on AWS, a
    Key Vault on Azure, a conditioned Secret Manager grant on GCP), with
    `ClusterSecretStore` denied (CC6.1, CC6.3);
  - a `ResourceQuota` and `LimitRange` (A1.1);
  - Gatekeeper rules that admit only namespaces from stack config and keep
    route hostnames unique (D14);
  - a plan rule that ties every workload identity binding to a declared
    namespace and service account.
- **Every exempt namespace is listed.** Of the catalog's workload
  namespaces only `velero` is exempt, at `baseline`, because Velero's data
  mover pods run as root (D12). On emulator stacks only, `velero` is
  `privileged` for the node agent's file-system backup (D7), as its own
  entry. Platform system namespaces (such as
  `kube-system`), `gatekeeper-system` and the adopter's agent namespaces
  (D15) are exempt too, each an entry with an owner and the controls it
  skips: the catalog's namespaces in `compliance/exceptions.yaml`, the
  adopter's agent namespaces in `compliance/exceptions.d/<adopter>.yaml`
  (D1). Gatekeeper, Pod Security and the signature check (D16) take their
  exclusions only from those files, so no namespace is exempt without a
  reviewed entry. Each platform's system
  namespaces are confirmed at first deployment (D12).
- **Accepted gaps go in `compliance/exceptions.yaml`** (the catalog's) or
  `compliance/exceptions.d/<adopter>.yaml` (an adopter's, D1), with an owner,
  the controls affected and an expiry date of at most one year. A CI rule
  reads both and fails on expired or malformed entries.

### D7. CI/CD runs on Floci emulators only, on both engines

The detail (the workflow rule's full list, the backend settings per
emulator, the no-internet setup) is in
[`docs/ci-emulators.md`](../ci-emulators.md).

**No live cloud accounts.** Every pipeline that plans, applies, deploys or
releases targets Floci, floci-az or floci-gcp running in the CI job's own
Docker. No workflow holds cloud credentials, cloud-side OIDC trust is not set
up, and no account IDs, subscription IDs or project IDs are stored in the
repo's secrets or variables. Live-cloud deployment happens only in adopters'
own pipelines, in their fork or their own repo (D1).

**Enforced by policy, not convention.** A Rego rule,
`stacks/schemas/opa/ci/workflows.rego`, fails a PR whose workflows:

- request OIDC tokens or `write-all`, read cloud-credential secrets, use a
  cloud login action, or point a cloud endpoint anywhere but a local
  emulator;
- trigger on `pull_request_target`, merge PRs or turn on auto-merge (D10),
  grant write permissions (except, in `ai.yml`,
  `pull-requests: write` on its `review-pr` job, and `contents: write` and
  `pull-requests: write` only on its `resolve-comments` job, D10; and `issues:
  write` in `upstream-drift.yml` and the scanner workflow, which open
  tracking issues, D5 and D10), or mint a GitHub App token outside
  `release-please.yml` (D10);
- reference an action by tag or branch instead of a full commit SHA (the
  repository's `sha_pinning_required` setting is on too), name an image
  (a job or service container, a step's `image` input, or a matrix value
  feeding one) without a digest, or lack a top-level `permissions:` block.

**Everything runs through Atmos.** The IaC, the emulators and every tool are
Atmos-managed, so a local run is the CI run:

- each task is an `atmos catalog <task>` custom command
  (`.atmos.d/commands.yaml`: vendor, validate, lint, policy, test, smoke,
  govcheck, scan, drift), with no Makefile; each command declares the CLIs
  it calls in `dependencies.tools`, at the `.tool-versions` versions (the
  lint checks), and Atmos installs them;
- files the catalog used to copy into vendored components (the legacy
  version policy, the single-account and emulator providers) are abstract
  components with `generate:` sections that a component inherits, and Atmos
  writes them on every terraform command; `vendor.lock.yaml` is the
  committed receipt `atmos vendor verify` checks;
- an emulator stack's default identity is the emulator one
  (`kind: aws/emulator`), so endpoints and test credentials come from Atmos,
  never from workflow environment variables; the global default identity is
  `ambient`, which leaves the environment alone;
- CI installs Atmos from the official `ghcr.io/cloudposse/atmos` image,
  pinned by digest, through a local action on the runner host (the
  emulators bind the host's 127.0.0.1), not the deprecated setup action;
- no emulator mounts the Docker socket, which would make code execution in
  a third-party emulator image root on the runner; a component whose
  emulated service needs containers adds the mount in its own PR, with an
  exceptions entry;
- every command writes its results to the GitHub job summary: native
  commands (`terraform plan`, `test`, `lint`) their own, the others a
  results table with the output of each failure
  (`scripts/atmos/report.star`, through Atmos's `ci` module).

Literal dummy credentials that emulators expect are allowed. The rule has
its own tests, and the exceptions file can't waive it. A fork that deploys
lists its deploy workflows in `.github/live-deploy-workflows.yaml` (empty in
the catalog); only those may log in to a cloud, and only through OIDC.

**Emulator wiring and state are stack configuration.** Emulator stacks point
providers at the emulator through Atmos's `providers:` section, so
components contain no emulator branches. Each job bootstraps
`<cloud>/tfstate-backend` in the emulator and keeps all state there, with
locking, under both engines
([evidence](0001-evidence.md#state-backends-on-the-emulators-2026-12-15)).

**What runs:**

- **Both engines** (`engine: [terraform, opentofu]`) on every
  engine-dependent job, both legs required.
- **Every PR, per engine:** `fmt -check`, `init`, `validate` and mocked
  `test` for every catalog-owned component, `init` + `validate` for legacy
  vendored ones, `tflint`, `atmos validate stacks`, the stack policy (layer 1), `opa test`,
  and the shared-interface lint (D3).
- **Every PR, once:** `gator verify` on the Gatekeeper constraint library
  (layer 3), with allowed and denied manifests for every constraint and
  exemption.
- **Emulator job, per engine and cloud:** plan, the plan policy (layer 2),
  apply where the emulator supports it, a known-bad manifest that
  Gatekeeper must deny (layer 3), and the
  backup-and-restore test (D12). In it:
  - **no destroy step:** the runner is discarded, so emulator stacks keep
    the production protections, and CI checks that deletes are refused
    where an emulator enforces them;
  - **only the clouds the deploy stacks use** run, derived from
    `atmos describe stacks`;
  - **the platforms' admission rules are copied** as Gatekeeper
    constraints, since the emulators run plain k3s; the one emulator-only
    exemption is the node agent's `hostPath` for file-system backup (D12).
    Pod Security `baseline` refuses any `hostPath`, so the emulator stacks
    label `velero` `privileged`, as an exceptions-file entry limited to
    emulator stacks, and a stack rule keeps `baseline` on every other
    stack. CI therefore doesn't test Velero under the production label;
    that is a first-deployment check (D12);
  - **the clusters have no internet access:** images are preloaded and a
    `DOCKER-USER` rule rejects container traffic to public addresses
    ([evidence](0001-evidence.md#no-internet-access-for-emulator-clusters-2026-12-15)).
    This is a second layer: the main control is that CI holds no cloud
    credentials (the workflow rule above). The rule has run only on Docker
    Desktop so far; PR 3 confirms it on a GitHub-hosted runner before the
    Floci leg relies on it, and every emulator job then checks that a pod
    can't reach a public address, so a rule that stops working fails the
    job;
  - emulator gaps are exceptions with an expiry, and each cloud's leg
    starts non-blocking and becomes required once stable on both engines.
- **CD is the release gate.** The Release PR merges only after the full
  emulator end-to-end run passes on both engines for every cloud the repo
  deploys to. "Deployed" in this repo's CD always means deployed to an
  emulator.
- **Emulator versions are pinned** by digest, like every image (D16).
- **The pull-through cache (D9) is off in every CI stack,** apart from one
  plan-only fixture.

### D8. Release and migration

This is breaking for adopters (new component paths, the end of "no committed
Terraform", and the versioning model), so it ships as `feat!` changes. The
catalog is pre-1.0 with `bump-minor-pre-major`, so release-please bumps the
minor version.

New deployments use the catalog-owned components. The vendored `vpc` /
`vpc-flow-logs-bucket` / `tfstate-backend` stayed as legacy (D2) until
`aws/network` and `aws/tfstate-backend` replaced them, and were then removed
(amended 2026-12-18; `v0.5.0` is the last release with them). Before that they
moved from AWS provider `~> 5.0` to `~> 6.75`. Each of the three was applied on
Floci with the 5.x provider and planned again on 6.75, on both engines, and
every plan was empty
([evidence](0001-evidence.md#legacy-components-from-aws-provider-5x-to-675-2026-12-17)).
The organization components need AWS Organizations, which Floci doesn't
emulate, so for them only `init` and `validate` have been run on 6.75; any
change an adopter's plan shows there goes in the release notes with the steps
to take.
Moving a live VPC onto `aws/network` would be a state migration with `import`
blocks, not an in-place upgrade. `docs/sandbox.md` says to stay on the old tag
or build the new network beside it.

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
| `helm` | Gatekeeper, Ratify (D16), Velero and External Secrets Operator, each as a local wrapper `Chart.yaml` that depends on the upstream chart and that its helmfile component deploys. Dependabot also bumps the images the charts reference, including Velero's plugin images | no: version updates |
| any tooling ecosystem we add (for example `gomod` for test helpers, `pip` for scripts) | | yes |

Rules:

- The `opentofu` ecosystem is not configured. Providers are declared only in
  `versions.tf` (D4), which the `terraform` ecosystem already covers.
- The `terraform` ecosystem is enabled only for catalog-owned components, not
  the legacy version policy (`stacks/catalog/versions/legacy.yaml`). The `CLAUDE.md` note that it is deliberately disabled is
  replaced.
- The tool pins (`.tool-versions`, every CLI, D5), the Atmos floor, the
  legacy overrides and the emulator images stay with `upstream-drift` (D5),
  since Dependabot has no ecosystem for them: the emulators are Atmos
  emulator components, pinned by digest in `stacks/catalog/emulator/` (D7).
  Its issues get the same human-approved bump PRs.

**Schedule.** Version updates run daily for `terraform` and `helm`, and
`upstream-drift` checks the emulator images weekly. A provider, image or chart fix then lands within a day of its release,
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

- Branch protection on `main` is two repository rulesets. The first
  requires the D7 checks and the AI review check (below), blocks force
  pushes and deletion, and nothing bypasses it. It names `engines-passed`,
  which fails unless every `test-engines` leg passed, rather than the legs:
  their names carry the Atmos version, so an Atmos bump would rename a
  required check that then never reports. The second requires **one approving review** for every PR,
  Dependabot's included, and code-owner review, and allows only squash
  merges. Repository auto-merge
  stays disabled, and no workflow merges PRs (the D7 workflow rule
  enforces this).
- **These settings need a public repository or a paid plan.** GitHub Free
  offers rulesets, branch protection and private vulnerability reporting
  only on public repositories. The catalog's repository is public, and all
  of them were turned on on 2026-12-17, with immutable releases (D8) and
  the SHA-pinning setting (D7). A fork that stays private on GitHub Free
  can't turn these on.
- **Code owners for every file.** Almost any file can weaken a control:
  `.atmos.d/` and `scripts/` run the policy checks and lints,
  `stacks/catalog/` and `components/` hold the D3 defaults
  (`deletion_protection`, `kms_rotation_days`, `zone_count`), which the
  SOC 2 rules check only on stacks that import the `soc2` mixin, and the
  helmfile components set identities, secret stores and Gateways. So
  `CODEOWNERS` starts with `*`. It then names the paths that set a control
  directly, so a fork can give them to its security owner: `compliance/`
  (exceptions, trusted images, the control catalog and CIS mappings),
  `stacks/schemas/opa/` (the stack, plan and workflow Rego),
  `stacks/mixins/compliance/` and `stacks/mixins/availability/` (which set
  the profiles the rules key on), `components/helmfile/k8s/` (the
  constraint library, the signature trust policy, the Pod Security labels,
  Velero, the evidence job, secret stores and Gateways), `.atmos.d/`,
  `scripts/`, `atmos.yaml` (which registers `schemas.opa`),
  `.tool-versions`, `stacks/catalog/emulator/` (the emulator digests) and
  `.github/` (the workflows, `dependabot.yml` and `CODEOWNERS` itself).
  The catalog's copy names the maintainer throughout.
- **Code-owner review doesn't reach the maintainer's own PRs.** The
  maintainer is the only code owner and bypasses the review ruleset
  (below), so on their own PRs code-owner review never applies; it does
  apply to Dependabot's and release-please's PRs, which the maintainer
  approves. On the maintainer's own PRs the AI review's question of
  whether a change widens a control is what remains.
- The reviewer checks that the D7 checks passed, reads the changelog of the
  bumped dependency, and gives a major version extra scrutiny, since a new
  major is adopted only in its own PR (D5).
- Security updates go in their own Dependabot groups (Dependabot can't
  label them apart from version updates), so they open as separate PRs
  named for the group, and are reviewed first.
- Commits that change what adopters run (providers, charts) use
  `fix(deps):`; actions and emulator images, which only CI runs, use
  `chore:` and don't trigger a release.
- Dependabot is the PR author, so a sole maintainer can approve its PRs,
  and the same holds for release-please's Release PRs. GitHub only blocks
  approving your own PRs.
- **release-please acts as a GitHub App, not with `GITHUB_TOKEN`.** With
  "Allow GitHub Actions to create and approve pull requests" off (below),
  `GITHUB_TOKEN` can't open the Release PR, and GitHub starts no workflows
  for events that token causes, so the required checks and the release
  gate (D7) would never report on it. The catalog's App is installed on
  its repository only, with Contents and Pull requests read and write and
  no webhook. `release-please.yml` mints a token limited to those two
  permissions on each run, and it expires after an hour; the workflow's
  own `GITHUB_TOKEN` has no permissions. The App's private key is a
  repository secret that only that workflow reads, and the D7 workflow
  rule refuses App tokens in any other workflow. It isn't a cloud
  credential. The rulesets keep the token from pushing to `main`. A fork
  creates its own App.

**One maintainer: a logged bypass and a required AI review.** The catalog
has one maintainer, and GitHub doesn't count an author's approval of their
own PR, so the maintainer's own PRs could never be approved. The
review ruleset therefore lets the repository owner bypass it for pull
requests only. The checks ruleset still applies, and GitHub records every
bypass. To make up for the missing second person:

- **Every PR gets an AI code review as a required check.** The maintainer
  fixes or answers each finding before merging. The job skips Dependabot
  PRs and PRs from forks, which get no repository secrets; a skipped job
  passes a required check, so those PRs rely on the maintainer's approval,
  which they need anyway (Dependabot's are not the maintainer's work, and a
  fork's come from outside). On the paths `CODEOWNERS` names, the
  review also asks whether the change widens a control and whether the PR
  says why.
- **The AI reviews; it doesn't approve.** The maintainer configures and
  starts it, so it isn't separation of duties, and it reads text the PR's
  author wrote, so a PR could steer an approval. It is recorded as a
  compensating control, not as a second reviewer.
- **It runs as a workflow with the least it needs.** The catalog uses the
  Claude Code GitHub Action in `.github/workflows/ai.yml`, since
  Copilot code review needs a paid Copilot plan. Only that workflow reads
  its token (a repository secret), and the D7 workflow rule checks that it
  is triggered by `pull_request` (never `pull_request_target`), uses
  `GITHUB_TOKEN` with `contents: read` and `pull-requests: write` (to post
  comments) and no `id-token`, and that the repository keeps "Allow GitHub
  Actions to create and approve pull requests" off, so it can't approve.
  The workflow passes `GITHUB_TOKEN` to the action explicitly, so the
  action does no OIDC token exchange. Claude's tools are a strict list:
  read the PR and committed files and post inline comments, nothing that
  could post a runner file or the environment holding its token.
- **It resolves its own threads once they're addressed.** Each review gets
  the PR's open threads it started, with replies from people with write
  access, doesn't repeat those findings, and names the threads the diff or
  a reply has dealt with. A separate `resolve-comments` job resolves only those
  threads, after checking each is an open bot thread on that PR. GitHub
  refuses to resolve a thread without `contents: write` (undocumented;
  checked 2026-12-16 in the workflow's own runs), so the D7 rule allows
  it, with `pull-requests: write`, in this one job, which checks out
  nothing and runs no Claude or PR code. The `review-pr` job keeps `contents: read`.
  The rulesets keep that job's token from pushing to `main`, like the
  release-please token above; the job runs only its fixed script, and
  a change to it is a change to `.github/`, which code owners cover.
  The token isn't a cloud credential, so the no-live-accounts rule is
  unaffected. Another reviewer, such as a GitHub App, can replace it under
  the same rules.
- **CodeRabbit is an optional second AI reviewer.** Its GitHub App, free for
  public repositories, also reviews Dependabot and fork PRs, which
  `review-pr` skips. It is set to comment only: `.coderabbit.yaml` turns
  off approvals and every code-writing feature that has a setting. The one
  without is `@coderabbitai local commit`, with which someone who already has
  write access commits a change it proposed. It isn't a required check,
  since it is rate-limited and nothing bypasses the checks ruleset, and it
  doesn't replace `review-pr` or the maintainer's approval. The trade-off is
  access: the App holds write access to code and workflows, which that file
  can't narrow. The rulesets keep it from pushing to `main`, but a branch it
  pushed could run a changed workflow with the repository's secrets. So it is
  installed on this repository only, and uninstalling it is the way to
  revoke that access. A fork doesn't need it.
- **Forks replace the bypass with a second person.** An adopter takes
  catalog releases through its own PRs, and its review of them is its
  CC8.1 control. The adopter guide tells it to remove the owner bypass and
  require an approval from someone other than the author, with its
  security team as code owners.

**Reporting vulnerabilities.** `SECURITY.md` names the supported version
(the latest release) and the route for reports: GitHub's private
vulnerability reporting, turned on for the repository, so a report never
starts as a public issue. A fix ships as a patch release with a GitHub
security advisory.

**Reaching adopters.** Adopters take releases (by tag or by merging a
release into their fork, D1), so a fix on `main` doesn't
protect anyone until it is released. Dependabot commits use the
`fix(deps):` prefix, so release-please opens a patch Release PR, and that
Release PR still needs the emulator end-to-end gate (D7) and a maintainer's
approval, like any other PR.

### D11. Networking built for zone failure

Each `<cloud>/network` component is designed so that losing one zone doesn't
cut a cluster off. The per-cloud detail is in
[`docs/networking.md`](../networking.md).

- **Three zones by default.** The network creates private node subnets and
  private-endpoint subnets in each of `zone_count` zones (default 3, from the
  D3 interface). The SOC 2 profile rejects fewer than 3 (D12).
- **Egress survives a zone.** AWS gets one NAT gateway per zone, Azure one
  zone-redundant StandardV2 NAT gateway, with AKS Automatic in the
  catalog's own virtual network, and GCP gets Cloud NAT, which is regional.
  That AKS Automatic accepts a StandardV2 gateway is unverified and is the
  first check in PR 5. Regions without StandardV2 are rejected by a
  `validation` block; a fork that must use one builds AKS Standard with
  zonal node pools (D1).
- **Egress filtering is the adopter's, without a fork.** Network policies
  hold pods to their declared egress (D6), but nodes and platform
  components can reach any internet address through NAT. Each network
  component takes an optional `egress.next_hop` that sends the default
  route to the adopter's firewall or transit network instead of NAT. The
  firewall and its rules are the adopter's.
- **Cloud services are reached privately:** VPC endpoints, Private
  Endpoints and Private Google Access, which also narrows the egress D9's
  upstream registries need.
- **An address plan that never needs renumbering.** Adopters keep CIDR
  allocations in their own stacks, and a CI lint over
  `atmos describe stacks` fails on overlapping ranges across regions, and
  across clouds when an adopter uses more than one. Pod addressing follows
  each cloud's CNI default.
- **Internal load balancers span every zone.** No subnet is marked for
  internet-facing load balancers (D14). Region-level failover isn't part
  of the catalog (D1, D12).
- **Flow logs and the deny-all default** from D2 apply to every zone's
  subnets.

### D12. High availability and disaster recovery

The design detail (per-cloud protection, Velero's identity and permissions,
the runbooks, drills, the policy rules and the CI test's emulator settings)
is in [`docs/disaster-recovery.md`](../disaster-recovery.md). This section
records the decisions.

**HA (zone failure) is the default.** The control planes are managed across
zones (EKS), SLA-backed (AKS Automatic) or regional (GKE Autopilot); the
platforms place, patch and replace nodes across every zone's subnets; and
Gatekeeper requires a PodDisruptionBudget and zone topology spread for
workloads with more than one replica (D6).

**Recovery means rebuilding the cluster and restoring its backups.** The
same procedure covers a lost cluster, a failed upgrade and a lost region:

- **A new cluster comes from the same stack.** Importing the catalog with
  another `environment` (for example `use1` and `usw2`) builds a second
  network and cluster from the same code, so rebuilding is an `atmos`
  apply. Recovery stays within the adopter's cloud; failing over to a
  different cloud is out of scope.
- **Recovery targets are the adopter's.** The catalog sets no RTO or RPO.
  It exposes `backup.schedule` (daily) and `backup.ttl` (30 days, D3), and
  the restore drill times each phase, so the adopter can measure its RTO.
- **Regional failover is fork territory (D1).** A warm standby cluster,
  DNS failover and active-active designs depend on the applications, so a
  fork builds them. The catalog creates no DNS records.
- **Velero on every cloud,** installed by an Atmos helmfile component: one
  backup tool and one restore procedure, instead of AWS Backup, Azure
  Backup for AKS and Backup for GKE, which each work differently.
  - Workload identity, no static keys (EKS Pod Identity on AWS).
  - Volume data goes into the backup bucket through the CSI snapshot data
    mover, with the node agent's `hostPath` off on every cloud, so no
    privileged workload and no Autopilot allowlist is expected; whether
    Autopilot and AKS Automatic admit the pods unchanged is a
    first-deployment check (below). The data
    mover pods run as root, which the `velero` namespace's `baseline` label
    allows (D6). On GKE the fallbacks, each an expiring exception, are a
    customer-owned allowlist, then Backup for GKE.
  - Kopia's repository password is generated, kept in the cloud's secret
    manager, replicated to the DR region and synced by External Secrets
    Operator (D13), never left at Velero's published default.
- **Backups survive a region loss and a hostile delete**
  (`<cloud>/backup-storage`): replicated to or located in another region;
  protected for their retention by a control that keeps old versions (S3
  Object Lock in compliance mode, a locked version-level immutability
  policy on Azure, 90-day soft delete on GCS); written by an identity that
  can't change that protection; and encrypted with a key that stays usable
  when the primary region is lost. On GCS, the project's own admins can
  set soft delete to 0 unless the organization policy
  `constraints/storage.softDeletePolicySeconds` forbids it, and that needs
  a Google Cloud organization, which a single-project adopter may not
  have (D14). The catalog can't see that policy, so a SOC 2 stack on GCP
  sets `soft_delete_org_policy_enforced: true` to state it is in place,
  for the adopter's auditor to check, or takes an exception accepting
  the gap.
- **State survives too:** each region's stacks keep state in their own
  region, versioned and replicated to the other.
- **Failed backups raise an alert (A1.2, CC7.2)** through each cloud's
  managed Prometheus (D15).
- **Decommissioning is an ordered procedure, not a destroy.** The
  protections here and in D15 and D17 stop deletes, so taking a cluster
  out of service is a series of reviewed changes spread over the
  retention periods: deletion protection comes off with an exception,
  backups go when their lock ends, evidence when
  `audit_log_retention_days` ends, and keys last, which disposes of
  any copy of the data they encrypted (C1.2). The order is in
  [`docs/disaster-recovery.md`](../disaster-recovery.md#decommissioning-a-cluster).
  CI never runs it (D7), so the adopter's first decommissioning is its
  test.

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
- disk keys on AKS Automatic and the CMEK StorageClass on Autopilot (D17);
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

**Enforced by policy.** On SOC 2 stacks, stack and plan rules citing A1.2
and A1.3 require three zones, the `standard` profile, backups to another
region with the cloud's protection, a named Kopia password secret, and
versioned state backends; the full list is in the DR note.

**Recovery is tested in CI, on emulators only (D7).** The emulator job
backs up a workload with a persistent volume from one k3s cluster, restores
it into a second and checks the data; where the emulator enforces the
cloud's protection, it also deletes the backup and recovers it with the
runbook's script. This proves the catalog's code, not an adopter's SOC 2
evidence (A1.3), which has to come from its own cloud. Emulator gaps are
exceptions with an expiry.

**Azure has no recovery runbook yet.** floci-az can't run blob versioning
or immutability ([#988](https://github.com/floci-io/floci-az/issues/988),
[#991](https://github.com/floci-io/floci-az/issues/991)), and recovering
a deleted backup needs Kopia roll-back steps of its own, as on AWS, so
PR 8 ships runbooks and scripts for AWS and GCP only. Until Azure's exist
and the CI test runs them, a SOC 2 stack on Azure needs an exception for
A1.3 recovery, with an owner and an expiry (open questions).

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

The catalog ships a check, run in CI on every mapping present, that
fails if a Level 1 item has no status, if a `catalog` item names a control
that isn't in `compliance/controls.yaml` or that no rule enforces at the
layer it names on a stack with only `cis-level1` on, if the mapping doesn't match the schema, or if a cluster on
the profile has no mapping for its cloud. The catalog can't know a
benchmark's items, so the mapping states how many Level 1 items there are
(`level1_items`) and the check compares the count. The catalog tests the check against a fixture mapping with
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
  per cluster, with an alert whenever break-glass is used. The deploy
  pipeline's identity is the only other one with cluster-wide access: it
  installs Gatekeeper, the NodeClass and the other cluster components
  (amended 2026-12-18, PR 3c);
- External Secrets Operator for secrets, through a namespaced
  `SecretStore` and identity per namespace (D6).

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
catalog's clusters, in a fork (D1) or in its own stacks. The per-cloud
detail is in [`docs/networking.md`](../networking.md#no-public-interfaces).

- **The cluster API is private only,** on all three clouds, with no input
  for a public endpoint or allowed CIDRs. GKE's DNS-based endpoint is off
  too: it is IAM-gated but reachable from the internet, so it counts as
  public. The API is reached from inside the network (the adopter's
  self-hosted runner, bastion or VPN); `az aks command invoke` is allowed,
  since it goes through Azure's management API with Entra ID and the
  cluster exposes no endpoint for it.
- **Workloads are exposed through internal Gateways only.** Every cloud
  uses the Kubernetes Gateway API, so workloads write the same `HTTPRoute`s
  everywhere (D3), and the catalog doesn't use `Ingress`. A `k8s/gateway`
  helmfile component creates each cluster's internal Gateway, and
  workloads only attach routes to it.
- **TLS 1.2 or later on the Gateways,** with certificates from the cloud's
  certificate service, so private keys never sit in the cluster. Whether
  the certificates come from a public or a private CA, and encryption
  between services, are the adopter's; inside the cluster the controls
  are default-deny network policies and namespace isolation (D6).
- **Internet exposure is out of scope.** An adopter who needs it puts an
  edge (a CDN, WAF or API gateway) in front of the internal Gateway, outside
  the catalog's clusters, reaching it over private connectivity. The WAF
  and any public certificate belong to that edge.
- **Nodes have no public IPs.** NAT gateways keep theirs, because they
  accept no inbound connections (D2, D11).
- **Storage and secret stores block public access.** Resources with a
  network setting (Azure Storage, Key Vault) turn public network access off
  and use private endpoints (D11), so the adopter's pipeline must run
  inside the network to reach Azure state and Key Vault.
- **S3 buckets accept requests only through the adopter's own VPC
  endpoints.** A bucket policy on every bucket the catalog creates (state,
  backups, evidence, flow logs, and their replicas) denies requests whose
  `aws:VpceAccount` isn't the adopter's account, so any S3 endpoint the
  adopter owns works: the network component's gateway endpoint in each
  region, and a DR network rebuilt in another region (D12) with no policy
  change. Three principals are exempt: AWS services that write to the
  bucket (`aws:PrincipalIsAWSService`, for flow logs and CloudTrail), the
  replication role (by `aws:PrincipalArn`, since S3 replicates from outside
  any VPC; AWS's replication guide, checked 2026-12-16) and the break-glass
  role. The gateway endpoint is free, and the adopter's pipeline already
  runs inside the network to reach the private cluster API. The state
  bucket exists before any network, so the pipeline has no endpoint to use
  yet; the bucket gets the policy on a second apply once `aws/network` is
  up, as the bootstrap already re-applies it (`docs/bootstrap.md`). On the
  other buckets the deny covers object requests, not the bucket's settings:
  the flow logs' bucket is created with the network itself, so a deny on every
  action would lock out whoever applies it (amended 2026-12-18, PR 3b).
- **GCS stays reachable with credentials only.** Restricting it to the
  network needs VPC Service Controls, which need a Google Cloud
  organization; a single-project adopter may not have one. GCS buckets
  therefore allow no `allUsers` or `allAuthenticatedUsers` and rely on
  IAM, and an optional `vpc_service_controls` input puts the project's
  storage in a service perimeter when the adopter has an organization.
  This differs from GKE's DNS-based endpoint, which the catalog turns off
  because the catalog itself would be creating an endpoint the internet
  can reach; GCS's API is Google's, like every cloud API the pipeline
  calls.
- **Enforced at two layers.** Plan rules fail any public endpoint,
  internet-facing load balancer, external Gateway class, public IP other
  than NAT's, public storage or Key Vault access, an S3 bucket without the
  `aws:VpceAccount` condition and its exemptions, and Gateway listeners
  without TLS 1.2 or later. Gatekeeper denies `Ingress` objects,
  `LoadBalancer` and `NodePort` Services, Gateways outside the catalog's
  namespace, and routes that attach to anything else.
- **Two parts are checked in PRs 3 and 5** before the components rely on
  them: an ACM certificate on an Auto Mode Gateway listener, and Key Vault
  certificate sync on the Azure Gateway path.
- **CI proves the rules, not the load balancers.** The emulators run k3s
  with no cloud load balancers, so CI tests the plan rules and the
  Gatekeeper denials (D7).

### D15. Monitoring, threat detection, audit-log export and evidence

The per-cloud detail is in
[`docs/monitoring-and-evidence.md`](../monitoring-and-evidence.md).

**Monitoring uses each cloud's managed Prometheus,** with no self-hosted
Prometheus or Alertmanager in the clusters. On AWS the metrics workspace
uses an AWS-owned key, because managed scrapers refuse a customer-managed
one; D17's customer-key rule covers Secrets, disks, backups and evidence,
not metrics.

The catalog ships a baseline of alerts, all routed to the stack's
`alert_destination` (D3), which the adopter owns:

- backups that fail or don't complete in time, and an unavailable backup
  location (D12);
- use of the break-glass group (D13);
- Gatekeeper audit violations and webhook errors (D6), and Ratify failing
  to answer (D16);
- Gateway certificates close to expiry (D14);
- a catalog key scheduled for deletion or disabled (D17), raised from the
  key service's audit events, not from Prometheus;
- namespace quotas close to their limits (D6);
- the API server reporting errors.

**Threat detection and image scanning are the adopter's, and SOC 2 stacks
must name them.** Both are turned on for a whole account, subscription,
registry or organization, usually by a security team, which a cluster
catalog doesn't do. The `soc2` profile requires `threat_detection` and
`image_scanning` (D3) to name the services, and a stack rule fails a SOC 2
stack that leaves either empty. The cluster components work alongside the
threat-detection agents, whose namespaces get the exemptions they need as
entries in the adopter's `compliance/exceptions.d/<adopter>.yaml` (D1,
D6). Trivy still scans the catalog's own images (D10).

**Application logs are the adopter's.** Where container logs go, their
retention and their encryption are the adopter's; the adopter guide lists
each cloud's default. Control-plane audit logs are the catalog's (D17).

**Audit logs are exported outside the cluster's account.** On SOC 2 stacks,
`audit_log_export` (D3) names a destination in another account,
subscription or project that the adopter controls and its SIEM reads, so
someone with control of the cluster's account can't erase the trail. A
stack rule requires the input, and a plan rule checks that the delivery
exists. These are deliveries between cloud services, so they add no public
interface (D14).

**Compliance evidence is kept in write-once storage for the audit
period.** A SOC 2 Type II report covers a period, usually twelve months,
and neither Gatekeeper, Azure Policy nor GitHub Actions keeps results that
long, so the catalog keeps its own:

- **admission denials** come from the control-plane audit logs, which
  record each denial and its message (confirmed on k3s in PR 6);
- **audit violations** come from a `k8s/evidence` CronJob that snapshots
  every constraint's status daily, the same way on all three clouds. It
  runs in the `compliance-evidence` namespace, which D6's network policy
  lets reach the API server and the evidence bucket, and its image is in
  `compliance/trusted-images.yaml` like the other catalog images (D16);
- **deployment evidence** comes from an `atmos catalog evidence` command that the
  adopter's pipeline calls after each apply, recording the stack and plan
  rules' OPA results, the plan's hash, the commit and the approver (CC8.1);
- **storage** is a `<cloud>/evidence-storage` bucket per stack region,
  separate from the backup bucket, with a *locked* retention equal to
  `audit_log_retention_days` (D3, D17), a catalog customer-managed key
  under D17's rules, and a locked replica in another region. The writers'
  identities can add objects but not delete them, and plan rules check the
  locks, the retention, the key and the grants.

The catalog's own CI runs aren't evidence: they prove the catalog's code
works, not the adopter's controls (as for restores, D12).
`docs/compliance.md` lists the evidence source of each control, and the
adopter guide says where an auditor finds it.

**Incident response stays the adopter's.** The catalog supplies what it
needs: the alerts, the exported audit trail, the evidence, the break-glass
procedure and the restore runbooks (D12). Evaluating, responding to and
recovering from incidents (CC7.3–CC7.5) is the adopter's process.

**CI proves the rules and the wiring, not the services.** The emulators run
k3s with no managed Prometheus or threat detection, so CI tests the plan
and stack rules, runs the alert rules through `promtool` unit tests, and
checks that the evidence storage refuses deletes where the emulator
enforces locks (an exception with an expiry on floci-az).

### D16. Image signing and digest pinning

The per-cloud detail is in [`docs/supply-chain.md`](../supply-chain.md).

**One verifier on all three clouds: Ratify behind Gatekeeper.** None of the
platforms offers a native check that blocks unsigned images at admission
and fits the single constraint library (D6): EKS has none, AKS Image
Integrity is an audit-only preview, and GKE Binary Authorization's
Sigstore check runs after deploy and only for Artifact Registry. Ratify, a
CNCF sandbox project, serves Gatekeeper as an external data provider and
verifies cosign and Notation signatures. A `k8s/ratify` helmfile component
installs it in `gatekeeper-system`, and a catalog constraint asks it about
every container, init container and ephemeral container image:

- **EKS and GKE** use the catalog's own Gatekeeper.
- **AKS Automatic** uses Ratify with the Azure Policy add-on's Gatekeeper,
  through a custom Azure Policy definition with effect `deny`, the same
  delivery path as the rest of the library (D6).
- **GKE Binary Authorization** is an optional, post-deploy second signal,
  not the enforcement point.

The pin stays on Ratify's 1.x chart until a stable 2.0 is released, which
`upstream-drift` tracks; moving to it is its own PR (D5).

**Rules on SOC 2 stacks** (enforcement is `deny`; elsewhere it is `warn`,
as in D6):

- **Images are referenced by digest** (`K8sImageDigests`), because a tag
  can be moved and a digest can't. The catalog's wrapper charts (D10) pin
  their images by digest too. Ratify's tag-to-digest mutation, on by
  default in its chart, is turned off (`provider.enableMutation: false`):
  it rewrites a tag to the digest it verified before `K8sImageDigests`
  runs, so tag-only references are never denied, and it rewrites
  Deployment and CronJob specs, which a GitOps or Terraform diff then
  fights. Its mutators also fail closed in every namespace but
  `gatekeeper-system`, `kube-system` and `dapr-system`, so with it on, a
  Ratify outage blocks pods even where no Ratify constraint applies
  ([evidence](0001-evidence.md#ratify-with-gatekeeper-on-floci-2026-12-15)).
- **Images must be signed by a key the stack trusts.** `image_signing` (D3)
  lists the verifiers and their public keys or certificates, never a
  private key, and a stack rule fails a SOC 2 stack that leaves it empty.
- **The adopter signs its own images** in its CI, with a key in the cloud's
  key service. Signing, key custody and who may sign are the adopter's.
- **Catalog images are trusted by digest** from
  `compliance/trusted-images.yaml`, each verified against upstream's
  signature where one is published and reviewed in its bump PR where not.
  The platforms' system namespaces are excluded, because the provider
  manages those images; they are the namespaces listed in the exceptions
  file (D6), not an open category.
- **If Ratify can't answer, the image is denied.** Ratify runs with at
  least two replicas across zones and a PodDisruptionBudget, and
  `gatekeeper-system` and `kube-system` are excluded so that the verifier
  can always restart. Two replicas work without Ratify's experimental
  high-availability mode, each with its own cache, so that mode isn't
  used. A failing verifier is a baseline alert (D15).
- **Signatures come from keys, without the public transparency log.**
  Adopters sign with keys in their cloud's key service, so `image_signing`
  turns cosign's transparency-log check off by default; uploading to the
  public Rekor log would publish image names and digests. An adopter that
  uses Rekor or keyless signing turns it on.

**Public registries stay allowed, and integrity doesn't depend on where an
image is pulled from.** Clusters pull outbound over NAT, so D14 holds.
Requiring the pull-through cache would contradict D9, since the cache
needs a credential the catalog can't create, and the digest and signature
rules give the same assurance whether or not it is on. An adopter who
wants no public registry lists only its own registry or the cache endpoint
in the allowed registries (D6).

**CI proves verification on the emulators** (PR 6): a signed test image is
admitted, and an unsigned image, a tag-only reference, an image signed by
an untrusted key and any image while Ratify is down are each denied. On
Floci with Ratify 1.4.9 and Gatekeeper 3.24.0, using cosign, four of the
five passed with mutation off, the setting the catalog ships; the
untrusted-key case was run only with mutation on, where it was denied
([evidence](0001-evidence.md#ratify-with-gatekeeper-on-floci-2026-12-15)).
PR 6 reruns it with mutation off and runs the cases on the other two
emulators; the Notation path is still to be run there too. The
AKS Azure Policy path and Ratify's high-availability setup on each
platform are first-deployment checks (D12).

### D17. Keys, secrets, retention and deletion protection

These controls are required on SOC 2 stacks whether or not an adopter turns
CIS on (D13). The CIS controls table maps them to benchmark sections.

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
be run destructively by mistake. D12 gives the full decommissioning
order.

**Secret values never enter Terraform state (CC6.1).** Anyone who can
read state could read a secret stored in it, so the catalog keeps them out,
in this order of preference:

1. **A reference, not a value.** Where a service reads its secret from the
   cloud secret store, Terraform passes the secret's ID or ARN. For example,
   FSx for Windows joins a self-managed directory through
   `domain_join_service_account_secret`, a Secrets Manager ARN, instead of
   `password` (aws provider 6.75 documentation, checked 2026-12-16), and
   Velero gets Kopia's password through External Secrets Operator (D12).
2. **Otherwise, write-only.** A value Terraform must set comes from an
   ephemeral resource (for example `ephemeral "random_password"`) and is
   written through a write-only attribute (`secret_string_wo` on AWS,
   `value_wo` on Azure, `secret_data_wo` on GCP, FSx's `password_wo`),
   which neither the state nor the plan keeps. PR 1's mocked tests confirm
   that both pinned engines handle ephemeral resources and write-only
   attributes.
3. **Otherwise, an exception that has to justify itself.** The entry, in
   `compliance/exceptions.yaml` for a catalog component or
   `compliance/exceptions.d/<adopter>.yaml` for the adopter's own
   resources (D1), names the exact resource address and
   attribute, why neither a reference nor a write-only attribute exists
   for it, and its compensating controls (rotating the secret after the
   apply, for example), with an owner and an expiry of at most one year.
   Both files are code-owned (D10). On the maintainer's own PRs, which bypass
   code-owner review, the AI review checks whether the entry widens a
   control and whether the PR says why.

Enforcement:

- **Plan rule:** it fails any sensitive value that the plan would store in
  state (the plan JSON's `after_sensitive`), and any non-ephemeral
  `random_password`, `tls_private_key` or secret version set through its
  plain attribute, unless an exception names that component, address and
  attribute. Sensitive outputs and data sources count, since state keeps
  them too.
- **Stack rule:** it fails secret values in stack configuration, by name and
  by recognizable format, on every stack and with no exceptions, and
  `!terraform.output` wiring never carries secrets. It can't recognize a
  secret with neither, so the plan rule is the backstop.
- **State is still protected.** Without secrets, state still maps the
  whole environment, so the SOC 2 profile requires the backend to use a
  catalog customer-managed key under the rules above, and only the deploy
  identity and the break-glass group can read it.

**Log retention.** Audit logs, and the compliance evidence (D15), are kept
for `audit_log_retention_days`, a shared input (D3) that defaults to 365.
The `soc2` profile requires at least 365, and the plan layer checks the
CloudWatch log group, the Log Analytics workspace, the GCP `_Default`
bucket and the evidence buckets.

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
  same tests planned for every emulator (D16; so far run on Floci).

### Negative / risks

- **We own every line, and every bug.** Upstream modules carry years of fixes
  for edge cases; ours start from zero. The tests, the plan policy and the
  emulator apply mitigate this, but they don't remove it.
- **More code to build before the first cluster ships,** especially three
  networks and three clusters.
- **Provider and cloud changes are now our work.** New EKS, AKS or GKE
  features, deprecations and provider majors all need us to act.
- **Two models coexist** (owned and legacy vendored) until the last legacy
  component is removed.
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
- **Decommissioning takes as long as the longest retention.** Backups,
  evidence and keys outlive the cluster by their lock and deletion
  windows, a year for evidence by default, and the procedure isn't
  tested in CI (D7, D12).
- **Azure costs a Key Vault per namespace.** Each has a private endpoint,
  and a removed namespace's vault stays for 90 days under purge
  protection (D6, D17). One vault with a role assignment per secret would
  avoid that, but only if every secret were declared in the stack.
- **Purge protection is permanent.** A Key Vault with purge protection
  can't be purged before its retention ends, so a mistaken vault or key
  occupies its name for up to 90 days (D17).
- **Rotated keys keep their old versions.** Data encrypted under an earlier
  version stays readable only while that version is enabled, so versions
  are destroyed by a reviewed step, never automatically (D17).
- **The catalog's own changes have one person behind them.** The
  required AI review and the logged bypass make up for a second reviewer
  only in part, so adopters keep their own two-person review of each
  release they take (D10).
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
- **Destroy the emulator stacks at the end of each CI job.** Rejected: the
  runner is discarded anyway, and a destroy would need weaker protections
  on the emulator stacks, so CI would test settings adopters don't
  deploy (D7).

## Implementation plan (one PR each)

1. **Foundations** (`feat!`, D8):
   - the new layout;
   - the `versions.tf` + `opentofu.tofu` convention and its lint;
   - Dependabot configuration, the two rulesets (required checks with no
     bypass; one approval and code-owner review with the owner's
     pull-request bypass), `CODEOWNERS`, the required AI review,
     `SECURITY.md` with private vulnerability reporting turned on, and the
     scanners (D10). The rulesets and private reporting were turned on
     on 2026-12-17, once the repository was public (D10);
   - immutable releases turned on, before the first release (D8);
   - every workflow action pinned by commit SHA, the SHA-pinning setting
     turned on, top-level `permissions:` in every workflow, and the
     matching `stacks/schemas/opa/ci/workflows.rego` checks (D7);
   - emulator images pinned by digest (D7);
   - the engine matrix in `validate` (fmt, validate, test, tflint), with a
     mocked test of an ephemeral value written through a write-only
     attribute on both engines (D17);
   - the `stacks/schemas/opa/ci/workflows.rego` no-live-accounts rule,
     with its tests;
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
1b. **Atmos-native tooling** (`feat!`, D5, D7): the Makefile replaced by
   `atmos catalog` commands, the copied overlays by generated files from
   stack configuration (the legacy version policy, the single-account
   provider), the Floci stack with its emulator identity, the D17 fixture as
   an Atmos component run by `atmos terraform test` and `lint`, the
   committed vendor lock, jq in the toolchain, Atmos from its pinned image
   in CI, and every job's results in the job summary.
2. **Policy scaffolding:** `schemas.opa` in `atmos.yaml`, the control catalog,
   the exceptions file, the secrets-in-state plan and stack rules (D17),
   stack-layer Rego with `opa test`, the `soc2` mixin, and the matrix
   generator.
2b. **Interface lint and CIS:** the shared-interface lint (D3), the optional
   `cis-level1` mixin, the CIS mapping schema, and the mapping check with
   its fixture (D13). Split from step 2 so that each PR is small enough to
   review in full.
3. **AWS:** split into four PRs, each small enough to review in full: 3a
   `aws/tfstate-backend`, the CI state backend on Floci, the AWS key and
   state-bucket plan rules and the second-plan drift check; 3b `aws/network`,
   itself split into its plan rules, the component and the CIDR-overlap lint;
   3c `aws/eks`, split into the EKS plan and version rules, the component, and
   the per-namespace access and secrets identities with the key-deletion
   alert; 3d `k8s/eks-auto-mode`. Together:
   `aws/tfstate-backend`, `aws/network` (D11) and `aws/eks`, with
   tests, plan rules, the `standard`/`minimal` profiles and a Floci plan/apply
   on both engines. `aws/eks` creates an Auto Mode cluster and its IAM OIDC
   provider; the `k8s/eks-auto-mode` component sets up its NodeClass, NodePools
   and network policy (D2, D6). Also the CI state backend on Floci and the
   no-internet setup with its preload list (D7). `aws/tfstate-backend` uses S3
   native locking (`use_lockfile`) and creates no DynamoDB table: native locking
   passed on Floci under both engines, and both engines support it. Also the
   Kubernetes version rule and `compliance/k8s-support.yaml` (D5), the D13
   and D17 cluster settings and plan rules for EKS, and the D15 inputs, export and
   plan rules. Also, in 3d, the snapshot controller and the Auto Mode
   VolumeSnapshotClass (D2), the optional `egress.next_hop` (D11), and the
   per-namespace secrets identities (D6), the key deletion windows, the
   key-deletion alert and cluster deletion
   protection (D17).
4. **GCP:** `gcp/tfstate-backend`, `gcp/network` and an Autopilot `gcp/gke`
   on floci-gcp,
   with the D13 and D17 settings and plan rules for GKE, and D15's, the
   per-namespace secrets grants (D6), and
   `egress.next_hop` (D11).
5. **Azure:** `azure/tfstate-backend`, `azure/network` and an AKS Automatic
   `azure/aks` (azapi for the cluster, D2) on floci-az, with the read-back check
   for the properties floci-az keeps, after checking a StandardV2 NAT gateway
   with AKS Automatic (D11). floci-az doesn't emulate `natGateways` today
   ([floci-io/floci-az#985](https://github.com/floci-io/floci-az/issues/985)),
   so either the emulator gains it first or the NAT gateway is an expiring
   exception in the Azure emulator leg. The D13 and D17 settings and plan
   rules for AKS, and D15's, including Key Vault purge protection, a Key Vault per
   namespace (D6), and `egress.next_hop`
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
   `atmos catalog evidence` command, and the check that audit logs record
   admission denials (D15),
   the `k8s/ratify` component, the digest and signature constraints with
   their Azure Policy definitions, `compliance/trusted-images.yaml` and the
   signing tests on all three emulators (D16),
   the External
   Secrets Operator components with a `SecretStore` per namespace and
   the `ClusterSecretStore` denial (D6), the `compliance-evidence`
   namespace (D15), in-cluster deny tests on all three
   emulators (D13), and the `gator verify` suites for every constraint
   (D7).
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
   rules, the AWS and GCP restore runbooks and their recovery scripts, the
   emulator stacks' `privileged` label on `velero`, and the emulator
   test (D12): backup, restore, delete, Kopia maintenance and recovery, with
   the emulator settings in `docs/disaster-recovery.md` (TLS, IAM
   enforcement, DNS overrides).
9. **Release gate:** the end-to-end emulator run on Release PRs, with the
   cloud set derived from the deploy stacks, both engines.
10. **Adoption:** the fork/vendor path split and its lint, the
    `live-deploy-workflows.yaml` allowance, and the adopter guide: both
    adoption modes and how to pick clouds (D1), the first-deployment checks
    (D12), the decommissioning procedure (D12), replacing the owner
    bypass with a second reviewer (D10), the options for
    reaching a private API, and turning on CIS
    Level 1 and building the mapping (D13). The DR and CIS notes link to it.
11. **Docs:** `docs/compliance.md` matrix, the README and `AGENTS.md` rewrite (`CLAUDE.md` imports it)
   for the new model, and the migration guide.

## Open questions

Each question says when it must be settled: before a PR in the
implementation plan, or deferred to a later ADR. This ADR can be accepted
once every "before PR" question is decided or explicitly deferred.

- **Organization tier:** *Decided in [ADR 0002](0002-retire-organization-tier.md)
  (2026-12-18).* Retired; account structure is left to adopters.
- **Foundation tiers on Azure and GCP:** *Deferred to a later ADR.* A follow-up
  ADR, or an adopter concern?
- **Azure backup recovery:** *Deferred; tracking only.* Write the Azure
  restore runbook and its script once floci-az supports blob versioning and
  immutability (#988, #991), and drop the A1.3 exception then (D12).
- **azurerm and AKS Automatic:** *Deferred; tracking only.* When azurerm
  supports the Automatic SKU, `azure/aks` moves off azapi (D2). Track it in
  `upstream-drift`?
