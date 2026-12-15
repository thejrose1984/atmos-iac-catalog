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
5. **Providers pinned at their latest stable release.**
6. **CI/CD runs only against cloud emulators** (the Floci family: Floci for
   AWS, floci-az, floci-gcp), never against live cloud accounts.
7. **Dependabot raises remediation PRs automatically**, and every one still
   needs a person's approval before it merges.
8. **Adopters choose their clouds and how they adopt.** A team can fork the
   repo or vendor its tagged components, and can deploy to one, two or all
   three clouds. Nothing assumes all three.
9. **HA and DR are part of the cluster design.** Networking and clusters
   survive the loss of a zone by default, and a cluster can be recovered in
   another region of the same cloud.
10. **Serverless clusters.** The cloud runs, scales and patches the compute;
    nobody using the catalog creates, sizes or patches nodes. Clusters that
    need customer-managed nodes are built in forks (D1), not in the
    catalog.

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
  overridden to `~> 6.75`, all seven current components initialize on AWS
  6.75.0 under both engines. But each upgrade means overriding someone else's
  metadata.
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
`required_version` in `.tf` files** and enforce it only from `.tofu` files.
When `x.tf` and `x.tofu` both exist, OpenTofu loads only `x.tofu`, and
Terraform ignores `.tofu` files entirely. So `required_providers` can live
once in a `.tf` file that both engines read, while each engine's version pin
lives where only that engine enforces it (D4). We verified this with both
engines. Today's overlay pins nothing for OpenTofu.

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
- **Emulators:** Floci stores Auto Mode's `computeConfig` and Fargate
  profiles as metadata, floci-az returns the AKS `sku` as sent, and
  floci-gcp round-trips `autopilot.enabled`. All three still run a plain
  k3s cluster, so none of the platforms' admission restrictions apply in
  CI.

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
- No single zone failure takes down a cluster, and recovery to another region
  is planned and tested, not improvised.

## Decision

### D1. A catalog that ships its own code, adopted by fork or vendor

The catalog itself never applies to real clouds. Its deploy stacks are
**validated examples** (`stacks/deploy/examples/`). "Deploy a secure cluster"
means an adopter imports one `stacks/catalog/k8s/<cloud>` entry plus a
compliance mixin and gets a cluster with that profile's controls. There are two supported ways to
adopt it:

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
exact objects are confirmed against AWS's documentation in PR 3.

**AKS Automatic is the one resource not written with typed resources.**
azurerm 5.16.0 can't create it (no Automatic SKU, and a required system node
pool), so `azure/aks` creates the managed cluster with `azapi_resource`,
pinned to one `Microsoft.ContainerService/managedClusters` API version, and
uses typed azurerm resources for everything around it (identities, Key
Vault, diagnostic settings, role assignments).

**azapi on floci-az (checked 2026-12-15).** Terraform 1.14.9 and OpenTofu
1.12.3, with azapi 2.14.0, planned and applied an AKS Automatic cluster
(`Microsoft.ContainerService/managedClusters@2025-10-01`, SKU `Automatic`,
tier `Standard`) on floci-az, read it back with no changes, and destroyed
it. floci-az ran a real k3s cluster for it.
- The emulator stack points azapi at floci-az with its `endpoint` setting
  (a list: `resource_manager_endpoint` and
  `active_directory_authority_host` both floci-az's address) and
  `disable_instance_discovery = true`, and authenticates with floci-az's
  client secret. The engine runs in a Linux container that trusts floci-az's
  CA, and reaches floci-az as `localhost.floci.io`, which floci-az's
  certificate covers.
- floci-az stored the SKU, the network profile (Azure CNI Overlay with
  Cilium), the upgrade channels and the system pool, but dropped
  `oidcIssuerProfile` and `securityProfile.workloadIdentity`
  ([floci-io/floci-az#990](https://github.com/floci-io/floci-az/issues/990)),
  and `nodeProvisioningProfile`, `disableLocalAccounts` and `aadProfile`
  ([floci-io/floci-az#994](https://github.com/floci-io/floci-az/issues/994)).
- **The plan didn't show it.** azapi's `ignore_missing_property` is on by
  default, so a property the service doesn't return never appears as a
  change. The plan rules still check those settings, since they read the
  planned `body`. To catch an emulator or cloud that ignores a setting,
  the Azure leg also reads the cluster back after apply and compares the
  properties floci-az keeps; the dropped ones are exceptions with an expiry
  until floci-az stores them.

The plan rules for that one
resource read its `body` at the pinned API version (D6). When azurerm can
create an AKS Automatic cluster, `azure/aks` moves to it in its own PR. The
alternative, AKS Standard with node autoprovisioning, was rejected: it keeps
a customer-managed system node pool, which requirement 10 rules out.

Rules:

- **No third-party modules by default.** A third-party module (Cloud Posse,
  `terraform-aws-modules`, AVM, `terraform-google-modules`, …) is allowed only
  through its own ADR stating why provider resources aren't enough. It is then
  pinned exactly.
- **Every component is self-contained,** so a adopter can vendor it alone:
  no `../` module paths, no remote-state lookups, no role assumption inside the
  provider block. Credentials come from the environment (Atmos auth or the
  adopter's CI). Inputs from other components are wired in stack config with
  Atmos `!terraform.output`.
- **Secure by default.** The insecure option is never the default, and HCL
  `validation` blocks reject unsafe combinations, such as a public API with no
  allowed CIDRs. These guardrails hold even for adopters who don't run the
  OPA policies.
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
        api_public: false
        api_allowed_cidrs: []
        secrets_encryption: true
        audit_logs: true
        local_accounts: false
        audit_log_retention_days: 365   # D13
        operator_groups: []    # D13: namespace-scoped access
        break_glass_group: ""  # D13: cluster-admin, alerted on use
        zone_count: 3          # D12
        backup:
          enabled: true        # D12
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
inputs with the same names, types and defaults.

Target layout:

```
components/terraform/{aws,azure,gcp}/<component>/   # catalog-owned HCL
  versions.tf  opentofu.tofu                        # providers + engine pins (D4)
  tests/*.tftest.hcl                                # mocked-provider tests (D7)
components/terraform/<legacy>/component.yaml        # vendored, legacy (D2)
components/helmfile/k8s/{gatekeeper,velero,namespaces,external-secrets,eks-auto-mode}/  # D2, D6, D12, D13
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

### D5. Providers pinned at the latest stable release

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

| Layer | Tool | Checks | Runs |
|---|---|---|---|
| 1. Stack | Atmos `settings.validation` (`schema_type: opa`) | the shared cluster inputs, for stacks whose `settings.compliance` lists `soc2` | `atmos validate stacks` (existing CI job), and automatically before every plan/apply |
| 2. Plan | `opa eval` on `<engine> show -json` | the resources the engine will actually create: endpoint access, encryption, logging, node security | emulator plan job, once per engine |
| 3. Runtime | OPA Gatekeeper + `gatekeeper-library` constraint templates, plus Pod Security Admission `restricted` | admission control and audit inside the cluster | in-cluster; CI on the emulators' k3s clusters |

Choices inside D6:

- **One constraint library, delivered two ways.** On EKS and GKE,
  Gatekeeper is installed by an Atmos helmfile component. We don't use GKE
  Policy Controller, which brings its own Gatekeeper. AKS Automatic already
  runs Gatekeeper through the Azure Policy add-on, and a second Gatekeeper
  beside it isn't supported, so on AKS the same constraint templates are
  delivered as Azure Policy custom definitions for Kubernetes and assigned
  to the cluster. The Rego, the constraints and their tests are shared; only
  the delivery differs, and the in-cluster deny tests run against both. The
  AKS path is untested on floci-az, which has no Azure Policy add-on, and
  Gatekeeper on GKE Autopilot is untested too, since floci-gcp doesn't apply
  Autopilot's restrictions. Both are first-deployment checks (D12).
  AKS Automatic's own deployment safeguards and baseline Pod Security stay
  on; the catalog's constraints are stricter, and the `velero` namespace is
  excluded from both, as in the Pod Security exemption below. Enforcement is `deny` on stacks with a compliance
  profile and `warn` elsewhere. Rules that need other objects (a namespace's
  network policies, role bindings) use Gatekeeper's replicated data and run
  in audit, because admission can't see an object that doesn't exist yet;
  their audit results are the evidence (D13).
- **Plan rules match typed resources** (`aws_eks_cluster`,
  `google_container_cluster`, and the azurerm resources around the AKS
  cluster). Owning the code means the resource shapes are known and stable.
  The AKS cluster itself is an `azapi_resource` (D2), so its rules read the
  `body` at the pinned API version, and a test fails if the API version
  changes without the rules being reviewed.
- **Image-source rules don't assume a cache.** The Gatekeeper allowed-registries
  constraint takes its list from stack config. That list holds the upstream
  registries, plus the cache endpoint only when D9 is turned on.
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
  - **Enforced on the emulators (checked 2026-12-15).** None of Floci,
    floci-az or floci-gcp starts k3s (1.37) with `--disable-network-policy`,
    and on all three a default-deny policy blocked pod-to-pod traffic, by
    Service name and by pod IP. Adding an allow policy for one labelled
    client (to the server, plus DNS) let that client through and kept a
    second client blocked. The in-cluster deny tests (PR 6) can therefore
    test network policy on every emulator.
- **Pod Security exemptions are explicit.** Velero's node agent mounts
  `hostPath` volumes (the pods' volume directories) to back them up, which
  the `restricted` and `baseline` Pod Security levels refuse. The `velero`
  namespace is therefore labelled `privileged` and excluded from the
  Gatekeeper constraints that forbid host access, and that exemption is an
  entry in `compliance/exceptions.yaml` like any other, with the controls it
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
  `ARM_METADATA_HOSTNAME`) to anything other than a local emulator address.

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

**Emulator wiring is stack configuration, not component code.** Emulator
stacks (`stacks/deploy/<cloud>/floci.yaml`) point providers at the emulator.
They use Atmos's `providers:` section, rendered as a `providers_override.tf.json`
that both engines read, plus the providers' endpoint environment variables.
Components contain no emulator branches. This replaces today's `floci-plan`
hack that deletes the vendored `provider.tf`.

**CI state lives in the emulator.** Each emulator job first applies
`<cloud>/tfstate-backend` to the emulator with local state, exactly as the
bootstrap does (D2), then runs every other component with the emulator's
object store as its backend: S3 on Floci, Blob Storage on floci-az, GCS on
floci-gcp. So `!terraform.output` wiring reads real state, and the
bootstrap is tested on every run. The state lasts only as long as the job.

**State backends on the emulators (checked 2026-12-15).** Terraform 1.14.9
and OpenTofu 1.12.3 each ran init, apply and a no-change plan against every
backend below. Each then held the lock with a long apply while a second
`plan -lock-timeout=0s` ran. The second plan was refused every time, and the
final plan showed no changes.

| Backend | Emulator | Lock refusal seen |
|---|---|---|
| `s3` with `use_lockfile = true` | Floci | S3 conditional write, `PreconditionFailed` |
| `s3` with `dynamodb_table` | Floci | DynamoDB conditional `PutItem` failed |
| `azurerm` with an access key | floci-az | blob lease, "state blob is already locked" |
| `azurerm` with `use_azuread_auth` (Entra ID, no key) | floci-az | blob lease |
| `gcs` | floci-gcp | `412 conditionNotMet` on `ifGenerationMatch=0` |

So there's no local-state fallback. The emulator settings live only in the
CI backend override that the emulator jobs render, never in stacks or
components:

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

- Every engine-dependent job runs in a matrix over `engine: [terraform, opentofu]`,
  selected through `ATMOS_COMPONENTS_TERRAFORM_COMMAND`. Both legs are required
  checks.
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
    exemptions the catalog configures in production (the `velero`
    allowlist), so CI fails where the real platform would.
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
- **Emulator versions are pinned** (image tag or digest) like any other
  dependency, and bumped in their own PRs.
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
- **How:** `pull_through_cache.enabled` defaults to `false`. A adopter turns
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
  is enforced through the allowed-registries constraint whether or not a cache
  is used.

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
| `helm` | Gatekeeper, Velero and External Secrets Operator, each as a local wrapper `Chart.yaml` that depends on the upstream chart and that its helmfile component deploys. Dependabot also bumps the images the charts reference, including Velero's plugin images | no: version updates |
| any tooling ecosystem we add (for example `gomod` for test helpers, `pip` for scripts) | | yes |

Rules:
- The `opentofu` ecosystem is not configured. Providers are declared only in
  `versions.tf` (D4), which the `terraform` ecosystem already covers.
- The `terraform` ecosystem is enabled only for catalog-owned components, not
  `overlays/`. The `CLAUDE.md` note that it is deliberately disabled is
  replaced.
- The engine pins (`.tool-versions`) and the legacy overrides stay with
  `upstream-drift` (D5).

**Schedule.** Version updates run daily for `terraform`, `docker-compose` and
`helm`. A provider, image or chart fix then lands within a day of its release,
even though no advisory will trigger it. Updates are grouped per ecosystem to
keep the PR count manageable. Security updates are never delayed by grouping or
cooldown.

**Detection.** Because the advisory database is blind to these ecosystems, a
Trivy job scans on every PR and daily on `main`:
- the emulator, Gatekeeper, Velero (server, plugins, node agent) and
  External Secrets Operator images, for CVEs;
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
  integration needs (on AWS, the `kubernetes.io/role/internal-elb` and
  `kubernetes.io/role/elb` tags) so load balancers span every zone.
  Region-level failover is done in DNS (D12), not in the network component.
- **Flow logs and the deny-all default** from D2 apply to every zone's
  subnets.

### D12. High availability and disaster recovery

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

**DR (region failure) means rebuild in another region, then restore.**

- **The DR region is another stack.** The same catalog imports with a
  different `environment` (for example `use1` and `usw2`) produce a second
  network and cluster from the same code, so recovery is an `atmos` apply, not
  a runbook of manual steps. DR stays within the adopter's cloud. Failing over
  to a different cloud is out of scope.
- **Recovery modes,** set per stack:
  - `backup-restore` (default): the DR cluster is created when needed and
    workloads are restored from backup. RTO is hours, and RPO equals the
    backup schedule.
  - `warm-standby` (opt-in): the DR cluster runs all the time at reduced
    size, and DNS failover moves traffic to it. RTO is minutes, at the cost
    of a second running cluster.
  - Active-active across regions is out of scope. It depends on how each
    application replicates its data, which a cluster catalog can't decide.
- **Velero on every cloud,** installed by an Atmos helmfile component like
  Gatekeeper and for the same reason: one backup tool and one restore
  procedure on every cloud, instead of AWS Backup, Azure Backup for AKS and
  Backup for GKE, which each work differently.
  - Velero authenticates through workload identity (EKS Pod Identity, AKS
    Workload Identity, GKE Workload Identity). No static keys. The cloud
    side is Terraform in `<cloud>/backup-storage`, next to the bucket it
    grants access to: on AWS the IAM role and its Pod Identity association;
    on Azure the user-assigned identity, its federated credential for
    `velero/velero` and the `Storage Blob Data Contributor` assignment; on
    GCP the bucket grant for the cluster's Kubernetes principal. The
    cluster components enable what this needs (Pod Identity, which Auto
    Mode includes; the AKS OIDC issuer and workload identity; the GKE
    workload pool).
  - **Velero's node agent needs an exemption on every platform.** It runs
    as a DaemonSet with `hostPath` volumes (D6). On GKE Autopilot that
    needs a customer-owned allowlist for the node agent, which the
    adopter's organization administrator approves through an organization
    policy; on AKS Automatic, the `velero` namespace is excluded from the
    deployment safeguards and Pod Security. On EKS Auto Mode, AWS
    describes the platform as fully Kubernetes conformant, but whether its
    managed nodes accept the node agent's privileged mounts is unverified.
    None of this is proven yet: the emulators don't apply
    the platforms' restrictions (D7). If an adopter's organization won't
    approve the Autopilot allowlist, Velero still backs up the Kubernetes
    resources, and volume data needs Backup for GKE; that fallback is an
    exception with an owner and an expiry.
  - Persistent volumes are backed up with Velero's data mover, which copies
    volume data into the backup bucket. A plain CSI snapshot stays in its
    own region and wouldn't survive losing it. Where a cluster has no CSI
    snapshot support, as on the emulators, Velero's file-system backup
    (Kopia, through its node agent) is used instead. The node agent needs
    the Pod Security exemption in D6.
  - **Kopia's repository password is set, stored outside the cluster and
    available in the DR region.** Kopia encrypts volume data with the
    password in the `velero-repo-credentials` secret, and Velero fills it
    with the fixed value `static-passw0rd` when none is set
    (`pkg/repository/keys/keys.go` in Velero 1.19). With the default, the
    encryption protects nothing; with a password that exists only in the
    lost cluster, the DR cluster can't read the backups. The Velero
    component therefore requires a generated password kept in AWS Secrets
    Manager, Key Vault or Secret Manager, replicated to the DR region, and
    synced into `velero-repo-credentials` by External Secrets Operator
    (D13) before Velero starts. A
    stack-layer rule fails a SOC 2 stack that doesn't name it. The 2026-12-15
    spikes restored across clusters only because both used the default.
- **Backup storage** (`<cloud>/backup-storage`):
  - The bucket is replicated to, or located in, a region other than the
    cluster's: S3 cross-region replication, Azure geo-redundant storage, or a
    GCS dual-region or multi-region bucket. On AWS the replica bucket has
    its own versioning and Object Lock, and replication copies delete
    markers only if configured to; the component leaves delete-marker
    replication off, so a delete in the primary never hides objects in the
    replica.
  - Backups are protected for their retention period, so ransomware or a
    mistaken delete can't remove them for good. Velero overwrites each
    backup's `velero-backup.json` when it finalizes the backup, and Kopia
    deletes and rewrites blobs in normal operation, so the control must
    keep old versions rather than refuse writes:
    - AWS: S3 Object Lock in **compliance** mode, which needs versioning;
      an overwrite becomes a new version and a delete adds a delete
      marker. Governance mode is not used: anyone with
      `s3:BypassGovernanceRetention` can remove it.
    - Azure: version-level immutability (versioning on), with the policy
      **locked**; an unlocked policy can be removed. Container-level
      time-based retention refuses overwrites and deletes, so it can't
      be used.
    - GCP: soft delete at its 90-day maximum. A bucket retention policy
      refuses overwrites and deletes, which breaks Velero and Kopia
      (D12), and GCS has no per-version lock that Velero or Kopia sets.
      Soft delete isn't WORM storage: recovery is a manual roll-back
      (below). Google's documentation (checked 2026-12-15) says no one can
      purge a soft-deleted object early, and shortening or disabling the
      policy doesn't shorten objects already soft-deleted; deleting the
      bucket soft-deletes it too. floci-gcp matches the object behavior
      but deletes a bucket for good, so CI can't test recovering a
      deleted bucket until
      [floci-io/floci-gcp#971](https://github.com/floci-io/floci-gcp/issues/971)
      is fixed. Two gaps remain, and `gcp/backup-storage`
      closes them:
      - Anyone with `storage.buckets.update` can set the duration to 0,
        and later deletes are then permanent. The adopter enforces the
        organization policy `constraints/storage.softDeletePolicySeconds`
        at the organization or folder, allowing only `7776000` (90 days),
        and keeps `orgpolicy.policyAdmin` away from the people who run
        the backup project. The component's documentation states this
        prerequisite; a project-level policy alone would not stop the
        project's own admins.
      - Deleting the project keeps soft-delete buckets only for the
        project recovery window if that is shorter than the soft-delete
        duration, and Google fully deletes a deleted project after 30
        days. The component puts a lien on the backup project, which
        blocks deletion "until an Organization Administrator or Project
        Owner removes the lien" (Resource Manager docs, checked
        2026-12-15). A lien stops accidents, not a malicious owner, so the
        backup project's owners are kept to a small group separate from
        the people who run the clusters.

      Velero's identity gets object permissions only
      (`roles/storage.objectAdmin`), not `storage.buckets.update`, so a
      compromised Velero can only make deletes that soft delete keeps.
      During an incident, pausing hard deletions on the bucket keeps
      soft-deleted objects past their retention duration.
  - **Velero's identity gets object access only,** never the bucket's
    configuration: on AWS the six S3 actions listed below; on Azure
    `Storage Blob Data Contributor` on the backup container; on GCP
    `roles/storage.objectAdmin` on the bucket. None of them can change
    the lock, the versioning or the soft-delete policy.
  - **Retention, Velero's TTL and cost are set together.** Velero deletes
    expired backups (30 days by default) and Kopia maintenance deletes
    unreferenced blobs, but under these controls nothing is freed until
    the protection ends. So on AWS and Azure the lock period equals the
    backup TTL, and:
    - AWS: a lifecycle rule expires noncurrent versions and removes
      expired delete markers once the Object Lock period has passed;
    - Azure: a lifecycle management rule deletes previous versions once
      the immutability period has passed;
    - GCP: soft-deleted objects are deleted by GCS at the end of the
      90-day window, whatever the TTL, so up to 90 days of deleted data is
      billed. The component documents that cost.
  - Backups include Kubernetes Secrets, so they are encrypted with a key
    that remains usable when the primary region is lost: an AWS multi-region
    key, a Cloud KMS multi-region key ring, or a Key Vault in the DR region.
    Access is limited to Velero's identity and the operators who restore.
- **State must survive too.** Rebuilding needs Terraform state. Each region's
  stacks keep state in a backend in their own region, so losing the primary
  region doesn't block applying the DR stack. Backends are versioned and
  replicated to the other region, so the primary's state isn't lost either.
- **DNS failover** is how traffic moves between regions: health-checked
  records in Route 53, Traffic Manager or Front Door, or Cloud DNS. The
  catalog documents the pattern. A DNS component is deferred (open questions).
- **Failed backups raise an alert (A1.2, CC7.2).** The Velero component
  ships Prometheus alert rules on Velero's metrics: one fires when a
  schedule's latest backup isn't `Completed` within its interval plus a
  grace period, one when a backup ends `PartiallyFailed` or `Failed`, and one
  when the backup storage location is `Unavailable`. The 2026-12-15 floci-gcp
  spike showed why the first is needed: under a bucket retention policy a
  backup retried in `FinalizingPartiallyFailed` forever and never failed.
  Where the alerts are routed is the adopter's choice; a broader monitoring
  design is an open question.

**Restore drills in the adopter's cloud (A1.3).** SOC 2 needs restores of
the adopter's own backups, tested on a schedule, with records kept for the
audit period. The Velero component ships the drill as a script: restore the
latest backup of each protected namespace into a temporary namespace of the
DR cluster (or a temporary cluster in `backup-restore` mode), check the
workload's own health probe, record the result and the backup's age, and
clean up. The `soc2` profile requires a drill schedule (quarterly by
default), and the adopter keeps the records, for example in the backup
bucket under its own retention. The catalog's emulator test is what keeps
the script working.

**First-deployment checks.** Some of this design can only be proven in a
real cloud, which the catalog never touches (D7). The adopter guide lists
them, and each adopter runs them on its first deployment and after each
platform change it is told about:
- Velero's node agent under each platform's exemption (above);
- Gatekeeper on GKE Autopilot, and the Azure Policy delivery of the
  constraint library on AKS Automatic (D6);
- AKS Automatic with a StandardV2 NAT gateway on a custom virtual network
  (D11);
- the providers' node-configuration statements behind the CIS node items
  (D13).

The catalog records what adopters report, with dates, in the adopter guide.

**Profiles.** `stacks/mixins/availability/standard.yaml` is the default and
sets everything above. `minimal.yaml` (one zone of subnets, one NAT gateway,
backups optional) is for sandboxes and is rejected on stacks with the SOC 2
profile. The serverless modes keep their control planes regional or
SLA-backed in every profile.

**Enforced by policy.** On SOC 2 stacks, rules cite A1.2 (backup and recovery
infrastructure) and A1.3 (recovery testing):

- the stack layer requires `zone_count >= 3`, the `standard` profile,
  `backup.enabled`, and a backup location outside the cluster's region;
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
up a workload, including a persistent volume, from one k3s cluster to the
emulator's object storage, restores it into a second cluster, and checks the
data. This proves the catalog's backup and restore code works; it is not
an adopter's SOC 2 evidence (A1.3), which has to come from its own
cloud. The test then deletes the backup with `velero backup delete`,
runs Kopia maintenance, recovers the deleted backup with the restore
runbook's script, and restores it again, on every emulator that supports
the cloud's protection (today Floci and floci-gcp). The roll-back below is
too fiddly for prose alone, so each runbook calls a script that the CI test
runs. A local spike on 2026-12-15 ran exactly this on all three
emulators (Velero 1.19.0, plugins 1.14.5, the emulators' `latest` images):
volume data written before the backup came back identical in the second
cluster on Floci, floci-az and floci-gcp.

- **File-system backup, not the data mover.** No emulator offers CSI volume
  snapshots: their k3s clusters provision volumes with the local-path
  provisioner. Velero skips `hostPath` volumes, but local-path v0.0.35 (the
  version k3s bundles) created `local` volumes, which Velero backed up. The
  test still asserts that every volume has a completed pod volume backup with
  data, so a provisioner change can't make it pass while backing up nothing.
- **Per cloud, as run:**

  | | Floci (AWS) | floci-az | floci-gcp |
  |---|---|---|---|
  | Object store and Velero setting | S3, `s3Url` + `s3ForcePathStyle` | Blob, `storageAccountURI` + `useAAD=true` + `caCert` | GCS at Google's own host name; no `storeEndpoint` |
  | Velero's credentials in CI | EKS Pod Identity or IRSA (both proven, with IAM enforcement on); no keys | AKS workload identity, no keys; floci-az doesn't check the federated credential ([#990](https://github.com/floci-io/floci-az/issues/990)) or role assignments ([#993](https://github.com/floci-io/floci-az/issues/993)) | Workload Identity Federation for Kubernetes (`external_account` file, projected token) with direct bucket access, under IAM enforcement; no keys |
  | Pods reach the emulator | by IP or container name (Floci's embedded DNS) | by IP; by Azure's own host names through a CoreDNS override | by IP; by Google's own host names through a CoreDNS override |
  | Kopia repository | works through `s3Url` | works through `storageAccountURI` | Kopia's GCS backend has no endpoint setting; it reaches floci-gcp through the DNS override. `STORAGE_EMULATOR_HOST` also works but sends no credentials, so it fails under IAM enforcement |
  | Immutability control enforced by the emulator | yes: Object Lock compliance mode refused a version delete, and Velero and Kopia ran on a locked bucket | no: blob immutability policies return 501 Not Implemented ([#988](https://github.com/floci-io/floci-az/issues/988)) | objects: yes, soft delete behaves as GCS documents (no early purge; policy changes don't shorten it). Buckets: no, a deleted bucket is gone for good ([#971](https://github.com/floci-io/floci-gcp/issues/971)). A retention policy is enforced too, but breaks Velero (below) |
  | Default storage class | off, as on EKS; CI sets `FLOCI_SERVICES_EKS_DEFAULT_STORAGE_CLASS=true` | local-path | local-path |

- **Workload identity on Floci (2026-12-15).** Velero ran keyless on Floci
  through both EKS mechanisms. In one cluster, Pod Identity (the
  `eks-pod-identity-agent` add-on plus an association for `velero/velero`)
  backed up a namespace. In a second cluster, IRSA (the service-account
  `eks.amazonaws.com/role-arn` annotation) restored it with identical volume
  data. Floci's webhook gave credentials to both the Velero server and its
  node agent, so Kopia used them too. Floci enforced the IRSA trust policy:
  a token for another service account was refused. What the emulator stacks
  need:
  - `FLOCI_TLS_ENABLED=true`. Without TLS, Floci doesn't install the
    mutating webhook, and pods get no credentials.
  - An IAM OIDC provider for the cluster's issuer, created explicitly as on
    real AWS. `aws/eks` creates it, so CI exercises that code.
  - `FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true`. It is off by default, and
    without it Floci doesn't evaluate role permission policies, so a role
    with too few permissions would still pass. Floci doesn't check the
    `test` key that CI's own calls use, so only the roles the pods assume
    are checked.
- **IAM enforcement on Floci (2026-12-15).** With enforcement on, the same
  backup (Pod Identity) and restore (IRSA) passed with identical volume
  data. Velero's role had only these S3 permissions, no `s3:*`:
  `GetObject`, `PutObject`, `DeleteObject`, `AbortMultipartUpload` and
  `ListMultipartUploadParts` on the bucket's objects, and `ListBucket` on
  the bucket. These are the S3 actions from the Velero AWS plugin's docs;
  the EC2 snapshot actions are left out, because Velero uses file-system
  backup. Floci evaluated the policy for both pods:
  - Without `s3:PutObject`, the backup failed with `AccessDenied` for the
    assumed Pod Identity session, in the Velero server and in Kopia.
  - Without `s3:ListBucket`, the IRSA cluster's backup storage location
    became `Unavailable` with `AccessDenied`.

  The run shows these permissions are enough, not that each is needed:
  `DeleteObject` and the two multipart actions are used only to delete a
  backup, for Kopia maintenance and for large uploads, which the spike
  didn't do. The CI test for D12 also deletes a backup and runs Kopia
  maintenance, so a missing permission there fails too.
- **Workload identity on floci-az (2026-12-15).** Velero ran keyless on
  floci-az: one AKS cluster backed up a namespace and a second restored it
  with identical volume data, Kopia included. Velero's workload identity
  credential exchanged a projected service-account token at floci-az's
  Entra, and Blob, with strict storage access on, accepted the resulting
  token and refused a request with no token or a forged one. What floci-az
  doesn't emulate, tracked in
  [floci-io/floci-az#990](https://github.com/floci-io/floci-az/issues/990):
  - **The trust check.** Entra issues a token for any client assertion
    (even a string that isn't a JWT); federated identity credentials are
    stored but never checked. A wrong issuer, subject or audience can't be
    caught on floci-az, unlike IRSA on Floci. The plan-layer rules (D6)
    check the federated credential's subject and audience instead.
  - **The AKS settings.** floci-az drops `oidcIssuerProfile` and
    `securityProfile.workloadIdentity` from a cluster, so it has no issuer
    URL.
  - **The webhook.** The emulator stacks add what the Azure workload
    identity webhook would inject (client ID, tenant, authority host and a
    projected token) to the Velero server and node agent.
  - **Role assignments (checked 2026-12-15).** floci-az stores role
    assignments but never evaluates them, as its RBAC docs say
    ([floci-io/floci-az#993](https://github.com/floci-io/floci-az/issues/993)). With strict
    storage access on, a token for a service principal with no role
    assignment created a container and wrote, read and deleted a blob;
    only a request with no token was refused (`401`). So the test that
    fails Velero for a missing permission, which passes on Floci
    (`AccessDenied`) and floci-gcp (`403`), can't fail on floci-az: a wrong
    or missing `Storage Blob Data Contributor` assignment is caught only by
    the plan-layer rules (D6) and in an adopter's subscription.

  What the floci-az emulator stacks need:
  - `FLOCI_AZ_TLS_ENABLED=true`, `FLOCI_AZ_TLS_PUBLIC_HOSTS=true` and
    `FLOCI_AZ_PARITY_OVERRIDES_STRICT_STORAGE_ACCESS=true`, the last so Blob
    checks the token.
  - A CoreDNS override (k3s `coredns-custom`) resolving
    `login.microsoftonline.com` and `<account>.blob.core.windows.net` to
    floci-az. Velero can't skip Microsoft's authority check, so with any
    other authority host the token request first goes to the real
    `login.microsoftonline.com` and is refused. Per-pod `hostAliases` aren't
    enough: the pods Velero 1.19 starts for each volume backup don't copy
    them.
  - Velero's location set to `useAAD=true`,
    `storageAccountURI=https://<account>.blob.core.windows.net` and floci-az's
    CA as `caCert`. The certificate doesn't cover
    `<account>.blob.localhost.floci.io`.
  - No outbound route from the clusters to the internet, so a wiring
    mistake fails instead of reaching real Azure. The spike's first
    attempts, before the override, sent unauthenticated discovery requests
    to `login.microsoftonline.com`. The clusters still need images
    (Velero, its plugins, the test workload), which they pulled from public
    registries during the spikes, so the CI job first loads the pinned
    images into each k3s node (k3s imports image tarballs), then puts the
    k3s containers on a Docker network without internet access. This is
    untested; PR 8 proves it before the requirement is enforced.
- **Workload identity on floci-gcp (2026-12-15).** floci-gcp stores a GKE
  cluster's `workloadIdentityConfig.workloadPool` but doesn't run GKE's
  metadata server, which is what Velero uses on real GKE
  ([floci-io/floci-gcp#973](https://github.com/floci-io/floci-gcp/issues/973)).
  Checked 2026-12-15 on a cluster with the node pool's
  `GKE_METADATA` mode: from a pod using a Kubernetes service account
  annotated with `iam.gke.io/gcp-service-account`, `metadata.google.internal`
  doesn't resolve, `169.254.169.254` times out, and floci-gcp's Compute
  metadata endpoint answers `404` because it serves only Compute instances,
  which it identifies by caller address. The emulator
  stacks use Workload Identity Federation for Kubernetes instead: a pool
  with one OIDC provider per cluster (the cluster's issuer and its JWKS
  inline), and an `external_account` credential file that exchanges the
  pod's projected token at STS. With IAM enforcement on, one cluster backed
  up a namespace and a second restored it with identical volume data,
  Kopia included. floci-gcp checked the trust chain:
  - a `velero/velero` token was exchanged and allowed to impersonate the
    `velero` service account; the `default` service account's token was
    exchanged but refused impersonation
    (`iam.serviceAccounts.getAccessToken` denied);
  - a token with the wrong audience, or presented to the other cluster's
    provider, was refused at the exchange;
  - without the bucket's `roles/storage.objectAdmin` grant, the backup
    storage location became `Unavailable` with `403`.

  The passing run gave the cluster's Kubernetes principal
  (`principal://.../subject/system:serviceaccount:velero:velero`) direct
  access to the bucket rather than impersonating a service account:
  floci-gcp's `generateAccessToken` accepts only the
  `devstorage.read_write` and `cloud-platform` scopes, and Kopia asks for
  `devstorage.full_control`
  ([floci-io/floci-gcp#970](https://github.com/floci-io/floci-gcp/issues/970)).
  Real GCP supports direct access too. What the floci-gcp emulator stacks
  need:
  - `FLOCI_GCP_SERVICES_IAM_AUTHORIZATION_MODE=enforce` and
    `FLOCI_GCP_TLS_ENABLED=true`. floci-gcp's certificate covers
    `*.googleapis.com`.
  - A CoreDNS override (k3s `coredns-custom`) resolving
    `storage.googleapis.com`, `sts.googleapis.com`,
    `iamcredentials.googleapis.com` and `oauth2.googleapis.com` to
    floci-gcp, and floci-gcp's CA in the Velero pods through
    `SSL_CERT_FILE`. Google's real URLs then go in the credential file,
    and Velero needs neither `storeEndpoint` nor `STORAGE_EMULATOR_HOST`.
    Google's Go storage client sends no credentials when
    `STORAGE_EMULATOR_HOST` is set, so under enforcement every call got
    `403`.
  - The projected token's audience set to the provider
    (`https://iam.googleapis.com/projects/<number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>`).
  - No outbound route from the clusters, with images preloaded, as for
    floci-az.
- **Emulator wiring stays in stack config (D7).** The emulator's address,
  the Floci, floci-az and floci-gcp settings above and the DNS overrides
  live only in the emulator stacks. Production stacks use workload identity and
  the real endpoints.
- **Immutability with Velero on floci-gcp (2026-12-15).**
  - **Bucket retention policy (one day):** Velero's finalizer could not
    overwrite `velero-backup.json` (`403 … subject to the bucket's retention
    policy`), so the backup stayed in `FinalizingPartiallyFailed`, retrying
    forever. Kopia could not delete its session marker, so the repository
    never initialized and no volume data was backed up.
  - **Soft delete (90 days), no retention policy:** backup and restore
    worked. After `velero backup delete`, the backup's 9 objects and
    Kopia's 6 were all soft-deleted, not gone. Undeleting them brought the
    backup back to Velero, but Kopia answered `snapshot not found`: a Kopia
    delete also writes new index and manifest blobs recording the deletion.
    Recovery worked once Kopia's prefix was rolled back to just before the
    delete (undelete the removed objects, delete the blobs written by the
    delete); the second cluster then restored the backup with identical
    data. The GCP restore runbook covers this roll-back.
- **Immutability with Velero on Floci (2026-12-15).** The bucket had
  versioning and Object Lock in compliance mode with a one-day default
  retention. Backup completed with no errors or warnings, Kopia included;
  finalizing wrote a second version of `velero-backup.json`, and each
  version carried `COMPLIANCE` retention. The second cluster restored the
  backup with identical data. `velero backup delete` added 15 delete
  markers and removed no version, and deleting a locked version was
  refused, with or without `--bypass-governance-retention`. Recovery has
  the same shape as on GCP, and the AWS restore runbook covers it:
  1. Remove the delete markers the delete created.
  2. Hide the blobs Kopia wrote at delete time (its `_log`, `q`, `s` and
     `xn0_` blobs from that session) with delete markers of their own.
  3. Restart Velero and its node agent on the restoring cluster, so
     Kopia drops its cached indexes.

  The second cluster then restored the deleted backup with identical
  data. Unlike GCS soft delete, no one can remove the locked versions
  before the retention period ends.
- **Rollout.** All three legs are expected to become required (D7). The
  floci-az leg can't test backup protection or recovery from a deleted
  backup until floci-az implements blob versioning and soft delete
  ([floci-io/floci-az#991](https://github.com/floci-io/floci-az/issues/991))
  and then version-level immutability
  ([floci-io/floci-az#988](https://github.com/floci-io/floci-az/issues/988));
  until then those checks are exceptions with an expiry. The floci-gcp leg
  can't test recovering a deleted bucket until
  [floci-io/floci-gcp#971](https://github.com/floci-io/floci-gcp/issues/971).
- **Not yet proven on emulators:** Velero on Azure against version-level
  immutability, and recovery from a deleted backup there. floci-az stores
  the blob versioning and soft-delete settings but doesn't run them
  (checked 2026-12-15): an overwrite keeps no previous version, a delete
  is permanent and Undelete Blob is `501`. Versioning
  ([#991](https://github.com/floci-io/floci-az/issues/991)) comes first; immutability itself is
  [#988](https://github.com/floci-io/floci-az/issues/988). Velero through GKE's own workload
  identity (the metadata server; floci-gcp has none, so CI uses
  federation; [floci-gcp#973](https://github.com/floci-io/floci-gcp/issues/973)), Velero's Azure role assignment (floci-az
  doesn't evaluate roles; [#993](https://github.com/floci-io/floci-az/issues/993)), Velero impersonating a service account on GCP (Kopia's
  scope is refused; [floci-gcp#970](https://github.com/floci-io/floci-gcp/issues/970)), the Azure federated
  credential's trust check (floci-az doesn't verify it; [#990](https://github.com/floci-io/floci-az/issues/990)), cross-region
  replication (each emulator
  has one local store), and snapshot behavior. The plan-layer rules (D6)
  still check those settings; they are proven only in adopters' clouds.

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
  Every setting in the table below is a component input with a default at
  least as strict as Level 1, so turning CIS on never means editing catalog
  code (D1). The `soc2` mixin doesn't require CIS, and CIS isn't a release
  gate for the catalog.
- **An adopter turns CIS on** by importing the `cis-level1` mixin and adding
  its mapping under `compliance/cis.d/<adopter>/`. With the mixin on, the
  stack layer refuses any setting below Level 1, and the mapping check
  below runs in the adopter's CI.
- **The catalog never claims compliance.** It says it provides controls
  that support SOC 2 and can be configured to meet CIS Level 1.

- **Which benchmarks.** The catalog's clusters are EKS Auto Mode, AKS
  Automatic and GKE Autopilot (requirement 10), and each has its own CIS
  benchmark: EKS Auto Mode 1.1.0, AKS Automatic 1.0.0 and GKE Autopilot
  2.1.0 on 2026-12-15. A fork that adds node-based clusters maps the EKS,
  AKS or GKE benchmark for those.
- **Most node items move to the provider.** The platforms own the nodes, so
  the kubelet and node OS items are `provider` items, backed by the
  provider's statement, and the settings below are the ones the platforms
  still leave to the customer.
- **Level 1 is the floor, not the ceiling.** Where a catalog default is
  stricter than Level 1 (in the GKE 2.0.0 benchmark, default-deny network
  policies, KMS secrets encryption, a private API endpoint and workload
  identity are Level 2 items), the default stays, and the mapping records
  the item as met beyond Level 1.
- **New benchmark versions** are the adopter's to adopt: they update their
  mapping from the new document. The catalog updates the table below when a
  new version adds a setting the components don't expose yet.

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

**Controls, by benchmark section.** The table names the decisions; item
numbers live only in the mapping files, because they differ per cloud and
version.

| Area (benchmark section) | EKS | AKS | GKE | Checked by |
|---|---|---|---|---|
| Control plane audit logs (2) | all control plane log types, including `audit` and `authenticator`, to a CloudWatch log group the component creates with its retention | diagnostic setting sending `kube-audit` and `kube-audit-admin` to a Log Analytics workspace with its retention | Cloud Logging for system components and workloads; Admin Activity audit logs go to the `_Required` bucket (400 days); the project's `_Default` bucket gets the profile's retention | plan |
| Worker nodes, kubelet (3) | managed by Auto Mode | managed by AKS Automatic | managed by Autopilot; the kubelet read-only port disabled through the cluster's node auto-configuration, since GKE enables it by default | plan, and the provider's statement |
| Node patching | Auto Mode replaces and patches nodes | AKS Automatic patches nodes and upgrades the cluster inside the maintenance window | a release channel; Autopilot upgrades and repairs nodes | plan |
| RBAC and service accounts (4.1) | access entries only (`authentication_mode = API`), no `aws-auth` ConfigMap | Entra ID with Azure RBAC for Kubernetes authorization; local accounts off | Google Groups for RBAC; client certificates and legacy ABAC off | plan, and Gatekeeper |
| Pod Security (4.2) | Pod Security Admission `restricted` (Level 1 asks for `baseline` or stricter) | same | same | Gatekeeper |
| Network policies (4.3) | VPC CNI network policy agent | Azure CNI powered by Cilium | Dataplane V2 | plan, and Gatekeeper audit (D6) |
| Secrets (4.4) | secrets from AWS Secrets Manager through External Secrets Operator; KMS encryption of Kubernetes Secrets with a customer-managed key | Key Vault; KMS etcd encryption with a Key Vault key | Secret Manager; application-layer Secrets encryption with a Cloud KMS key | plan, and Gatekeeper |
| Namespaces and general policies (4.5, 4.6) | workloads in their own namespaces, never `default`; seccomp `RuntimeDefault`, required by `restricted` | same | same | Gatekeeper |
| Registries and image scanning (5.1) | Auto Mode node role limited to read-only ECR access; allowed registries from stack config (D6); scanning turned on for the pull-through cache's repositories when D9 is on | kubelet identity limited to `AcrPull`; same | node service account limited to Artifact Registry reader; same | plan, and Gatekeeper |
| Cloud identity (5.2) | Pod Identity per workload, never the node role | workload identity per workload | Workload Identity Federation for GKE with the GKE metadata server (always on in Autopilot); a dedicated node service account with minimal roles, never the Compute Engine default | plan |
| Cluster networking (5.4, 5.6) | private endpoint, public access off by default; private nodes; network policy on | private API server; private nodes; network policy on | private nodes, VPC-native; private or DNS-based endpoint, with authorized networks when the public endpoint is on; VPC flow logs and intranode visibility | plan |
| Authentication (5.5, 5.8) | IAM through access entries | Entra ID | Google identities; no client certificates | plan |
| Other (5.10) | | | no alpha clusters; Kubernetes dashboard off; GKE security posture on | plan |

**What the runtime controls need.**

- **Namespaces come from one component.** Admission can't require a
  namespace to hold objects created after it, so the catalog doesn't rely
  on it. A `k8s/namespaces` helmfile component creates each workload
  namespace with:
  - the Pod Security labels: `enforce: restricted`, plus `warn` and `audit`
    at the same level;
  - the default-deny network policies and the DNS egress rule (D6);
  - the `default` service account with `automountServiceAccountToken:
    false`.

  Namespaces are declared in stack config, so they are DRY across clouds
  like everything else. Gatekeeper denies a namespace whose `enforce` label
  is missing or below `restricted`, unless it is listed in
  `compliance/exceptions.yaml` (only `velero`, D6). Its audit reports any
  namespace that lacks the network policies.
- **RBAC rules.** Gatekeeper denies bindings to `system:anonymous`,
  `system:unauthenticated` and `system:authenticated`, and to
  `system:masters`. Bindings to `cluster-admin` are allowed only for the
  break-glass group and the cloud's own system bindings. Audit reports
  roles with wildcards, access to Secrets, and the `bind`, `escalate` and
  `impersonate` verbs outside system roles; those Level 1 items are
  judgment calls that the audit report supports, not ones a rule can
  decide.
- **Pods.** Besides Pod Security, Gatekeeper requires pods that mount a
  service-account token to use a named service account, not `default`, and
  warns on Secrets passed as environment variables.
- **Human access.** Each cloud's cluster component takes two group inputs:
  operators (namespace-scoped roles) and break-glass (`cluster-admin`). An
  alert on the audit log fires whenever the break-glass group is used.
  Membership of both groups is the adopter's, and access reviews are an
  adopter process (SOC 2 CC6.2, CC6.3).
- **Reaching a private API.** With the endpoint private, the adopter's
  pipeline runs the helmfile components from inside the network (a
  self-hosted runner in the VPC or VNet), or through the cloud's managed
  path where one exists (GKE's DNS-based endpoint, `az aks command invoke`).
  The adopter guide covers the options; the catalog doesn't pick one.
- **External Secrets Operator** is installed by its own helmfile component
  and reads the cloud secret store through workload identity. It is how
  Kopia's repository password reaches Velero (D12), and how adopters are
  expected to deliver secrets.

**Log retention.** Audit logs are kept for `audit_log_retention_days`, a
shared input (D3) that defaults to 365. The `soc2` profile requires at least
365, and the plan layer checks the CloudWatch log group, the Log Analytics
workspace and the GCP `_Default` bucket.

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

## Consequences

**Positive**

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

**Negative / risks**

- **We own every line, and every bug.** Upstream modules carry years of fixes
  for edge cases; ours start from zero. The tests, the plan policy and the
  emulator apply mitigate this, but they don't remove it.
- **More code to build before the first cluster ships,** especially three
  networks and three clusters.
- **Provider and cloud changes are now our work.** New EKS, AKS or GKE
  features, deprecations and provider majors all need us to act.
- **Two models coexist** (owned and legacy vendored) until ADR 0002 resolves
  the Organization tier.
- One Gatekeeper library on every cloud forgoes the managed add-ons' native
  portal reporting.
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
  host-level workloads by default, so node agents (Velero's, security
  agents) need per-platform exemptions, and on Autopilot an organization
  administrator's approval. Customer-managed nodes are fork territory.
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
- **Recovery with `backup-restore` takes hours.** Adopters with tighter RTOs
  need `warm-standby` and its second running cluster.
- **CIS is left to adopters.** An adopter audited against CIS builds and
  maintains its own mapping, which needs a CIS account, and its own
  evidence. kube-bench has no profile for the EKS Auto Mode, AKS Automatic
  or GKE Autopilot benchmarks, so scanned evidence needs CIS-CAT Pro.
- **Node-level CIS items rest on the providers' statements.** Neither the
  emulators nor the adopter can scan serverless nodes.
- **Some Level 1 items are judgment calls** (minimizing access to Secrets,
  wildcard roles). The catalog reports them; the adopter decides.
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
- **Active-active across regions as the default.** Rejected: it depends on
  application data replication, which the catalog doesn't own.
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
   - the engine matrix in `validate` (fmt, validate, test, tflint);
   - the `ci/workflows.rego` no-live-accounts rule, with its tests;
   - legacy components raised to AWS `~> 6.75` through their override files;
   - the provider-currency check in `upstream-drift`;
   - the `account-map` `included_paths` fix.
2. **Policy scaffolding:** `schemas.opa` in `atmos.yaml`, the control catalog,
   the exceptions file, stack-layer Rego with `opa test`, the shared-interface
   lint, and the matrix generator. Also the optional `cis-level1` mixin,
   the CIS mapping schema, and the mapping check with its fixture (D13).
3. **AWS:** `aws/tfstate-backend`, `aws/network` (D11) and `aws/eks`, with
   tests, plan rules, the `standard`/`minimal` profiles and a Floci
   plan/apply on both engines. `aws/eks` creates an Auto Mode cluster and
   its IAM OIDC provider; the `k8s/eks-auto-mode` component sets up its
   NodeClass, NodePools and network policy (D2, D6). Also the CI state
   backend on Floci (D7). `aws/tfstate-backend` uses S3 native locking
   (`use_lockfile`) and creates no DynamoDB table: native locking passed
   on Floci under both engines, and both engines support it. Also the Kubernetes version rule and `compliance/k8s-support.yaml`
   (D5), and the D13 cluster settings and plan rules for EKS.
4. **GCP:** `gcp/tfstate-backend`, `gcp/network` and an Autopilot `gcp/gke`
   on floci-gcp,
   with the D13 settings and plan rules for GKE.
5. **Azure:** `azure/tfstate-backend`, `azure/network` and an AKS Automatic
   `azure/aks` (azapi for the cluster, D2) on floci-az, with the read-back
   check for the properties floci-az keeps, after checking a StandardV2 NAT
   gateway with AKS Automatic (D11). floci-az doesn't emulate `natGateways` today
   ([floci-io/floci-az#985](https://github.com/floci-io/floci-az/issues/985)),
   so either the
   emulator gains it first or the NAT gateway is an expiring exception in
   the Azure emulator leg. The D13 settings and plan rules for AKS.
6. **Gatekeeper and namespaces:** the Gatekeeper helmfile component for EKS
   and GKE and the Azure Policy custom definitions for AKS, the platform
   parity constraints for the emulators (D7), the
   constraint library (Pod Security labels, RBAC, pods, default-deny network
   policy and the `velero` exemption), the `k8s/namespaces` and External
   Secrets Operator components, in-cluster deny tests on all three
   emulators (D13).
7. **Opt-in pull-through cache** (D9) on all three clouds, with its validation,
   stack rules and the plan-only CI fixture.
8. **DR:** `<cloud>/backup-storage` (protection, lifecycle and replica
   settings, the GCP lien, Velero's cloud identity and grant), the Velero
   helmfile component (workload identity, the repository-password secret
   through External Secrets Operator, alert rules, and the node agent's
   Autopilot allowlist and AKS exclusions), the restore drill script and
   the first-deployment checks list, the HA/DR policy
   rules, the restore runbooks and their recovery scripts, and the emulator
   test (D12): backup, restore, delete, Kopia maintenance and recovery, with
   the emulator settings D12 lists (TLS, IAM enforcement, DNS overrides,
   preloaded images, no egress).
9. **Release gate:** the end-to-end emulator run on Release PRs, with the
   cloud set derived from the deploy stacks, both engines.
10. **Adoption:** the fork/vendor path split and its lint, the
    `live-deploy-workflows.yaml` allowance, and an adopter guide covering both
    modes and how to pick clouds (D1).
11. **Docs:** `docs/compliance.md` matrix, a guide to turning on CIS Level 1
    and building the mapping, the README and `CLAUDE.md` rewrite
   for the new model, and the migration guide.

## Open questions

- **Cluster tenancy:** one shared cluster per environment, or one per
  workload? This affects node-pool defaults and the Gatekeeper namespace
  policies.
- **Customer-managed keys beyond Secrets:** Kubernetes Secrets are
  encrypted with customer-managed keys on all three clouds (D13). Should
  node boot disks and persistent volumes use them too (GKE Level 2 items;
  EBS and managed-disk equivalents), at the cost of key management in every
  region?
- **Engine pins:** should the engines follow the same latest-stable rule as the
  providers? The pins are Terraform 1.14.9 and OpenTofu 1.12.3, while
  Terraform 1.15 and OpenTofu 1.13 are GA.
- **Organization tier (ADR 0002):** rewrite `organization`,
  `organizational-unit`, `account` and `account-map` as owned components, or
  retire them and leave account structure to adopters?
- **Foundation tiers on Azure and GCP:** a follow-up ADR, or a adopter
  concern?
- **RTO and RPO targets:** what recovery time and data loss must the default
  meet? The draft assumes hours (`backup-restore`), with `warm-standby` for
  tighter targets, and leaves the backup schedule to each stack.
- **Azure NAT on the emulator:** floci-az serves no `natGateways`
  resource type (checked against its source on 2026-12-14), so the Azure
  network can't be applied there as designed. Tracked in
  [floci-io/floci-az#985](https://github.com/floci-io/floci-az/issues/985);
  until it lands, the gap is an exception with an expiry (D7).
- **DNS failover component:** ship one per cloud, or leave DNS to adopters?
- **Monitoring and alerting (CC7.2):** D12 ships alert rules for backups
  only. Should the catalog ship a monitoring stack (Prometheus and
  Alertmanager, or each cloud's managed service) and alerts for the
  cluster itself, or leave both to adopters?
- **Pod Identity or IRSA by default on AWS:** both work with Velero on
  Floci (D12), and EKS Auto Mode supports both. Pod Identity needs no OIDC
  provider; IRSA also works on Fargate, which a fork might add. Which one
  should `aws/eks` wire up by default?
- **Velero on GKE Autopilot:** will adopters' organizations approve a
  customer-owned allowlist for Velero's node agent, or should the catalog
  default to Backup for GKE for volume data on GCP (D12)?
- **azurerm and AKS Automatic:** when azurerm supports the Automatic SKU,
  `azure/aks` moves off azapi (D2). Track it in `upstream-drift`?
