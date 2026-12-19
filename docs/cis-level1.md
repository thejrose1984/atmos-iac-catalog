# CIS Level 1 controls

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decision D13. The ADR records the decisions: CIS Level 1 is an optional
layer, adopters own the item-by-item mapping, and the catalog ships the
settings and controls with defaults at least as strict as Level 1. The
keys, secrets, retention and deletion-protection controls the table cites
are required on SOC 2 stacks either way and are decided in D17. This note
records which settings and controls meet each part of the benchmarks. It can
change as the components are built, but a change that contradicts D13 needs
a new ADR.

Item numbers aren't listed here. They differ per cloud and benchmark
version, and CIS publishes the item text only to account holders, so they
live only in each adopter's mapping
(`compliance/cis.d/<adopter>/<cloud>-<version>.yaml`).

## Turning it on

1. Import the profile in the deploy stack, with or without `soc2`:

   ```yaml
   import:
     - mixins/compliance/soc2
     - mixins/compliance/cis-level1
   ```

   Atmos then refuses a plan or apply whose shared cluster inputs are below
   Level 1. Where the clouds' benchmarks differ, the rule takes the stricter one.
2. Write a mapping for each cloud the stack's clusters run on, at
   `compliance/cis.d/<adopter>/<cloud>-<version>.yaml`, in the format of
   [`compliance/cis/schema.json`](../compliance/cis/schema.json). The items below
   are made up:

   ```yaml
   cloud: aws
   benchmark: CIS Amazon EKS Auto Mode Benchmark
   version: 1.1.0
   level1_items: 2 # count them in the benchmark
   items:
     - id: "9.1"
       summary: Your own words, not CIS's
       status: provider
       statement: https://example.com/shared-responsibility
     - id: "9.2"
       summary: Your own words, not CIS's
       status: catalog
       control: audit-logging # compliance/controls.yaml
       layer: stack # stack, plan or runtime
   ```

   An `adopter` item needs `guidance`, and a `not-applicable` one a `reason`.
3. Run `atmos catalog policy`. It fails if a cluster on the profile has no mapping
   for its cloud, or if an item credits the catalog with a control that no rule
   enforces at that layer yet. A rule counts only if it runs with `cis-level1` on
   alone: credit a control that only the `soc2` rules enforce as `adopter`, with
   guidance to import `soc2` too. [`compliance.md`](compliance.md) shows which are.

A fork's own cluster component isn't under `aws/`, `azure/` or `gcp/`. It counts as a
cluster only if it inherits the shared baseline, and it sets `settings.cloud` to say
which mapping applies. Without the inheritance, neither the profile's rules nor the
mapping check sees it:

```yaml
import:
  - catalog/k8s/baseline
  - mixins/compliance/cis-level1

components:
  terraform:
    eks-nodes:
      metadata:
        component: acme/eks-nodes
        inherits: [k8s-cluster/defaults]
      settings:
        cloud: aws
```

## Controls by benchmark section

"Checked by" names the layer whose rule checks the setting (ADR D6): `plan`
for the plan policy, `Gatekeeper` for admission and audit in the cluster.
The section numbers are those the three benchmarks share.

| Area (benchmark section) | EKS | AKS | GKE | Checked by |
|---|---|---|---|---|
| Control plane audit logs (2) | all control plane log types, including `audit` and `authenticator`, to a CloudWatch log group the component creates with its retention | diagnostic setting sending `kube-audit` and `kube-audit-admin` to a Log Analytics workspace with its retention | Cloud Logging for system components and workloads; Admin Activity audit logs go to the `_Required` bucket (400 days); the project's `_Default` bucket gets the profile's retention | plan |
| Worker nodes, kubelet (3) | managed by Auto Mode | managed by AKS Automatic | managed by Autopilot; the kubelet read-only port disabled through the cluster's node auto-configuration, since GKE enables it by default | plan, and the provider's statement |
| Node patching | Auto Mode replaces and patches nodes | AKS Automatic patches nodes and upgrades the cluster inside the maintenance window | a release channel; Autopilot upgrades and repairs nodes | plan |
| RBAC and service accounts (4.1) | access entries only (`authentication_mode = API`), no `aws-auth` ConfigMap | Entra ID with Azure RBAC for Kubernetes authorization; local accounts off | Google Groups for RBAC; client certificates and legacy ABAC off | plan, and Gatekeeper |
| Pod Security (4.2) | Pod Security Admission `restricted` (Level 1 asks for `baseline` or stricter) | same | same | Gatekeeper |
| Network policies (4.3) | Auto Mode's network policy controller (ADR D2) | Azure CNI powered by Cilium | Dataplane V2 | plan, and Gatekeeper audit (D6) |
| Secrets (4.4) | secrets from AWS Secrets Manager through External Secrets Operator; KMS encryption of Kubernetes Secrets with a customer-managed key | Key Vault; KMS etcd encryption with a Key Vault key | Secret Manager; application-layer Secrets encryption with a Cloud KMS key | plan, and Gatekeeper |
| Namespaces and general policies (4.5, 4.6) | workloads in their own namespaces, never `default`; seccomp `RuntimeDefault`, required by `restricted` | same | same | Gatekeeper |
| Registries and image scanning (5.1) | Auto Mode node role limited to read-only ECR access; allowed registries from stack config (D6); scanning turned on for the pull-through cache's repositories when D9 is on, and the adopter's scanner named in `image_scanning` (D15) | kubelet identity limited to `AcrPull`; same | node service account limited to Artifact Registry reader; same | plan, and Gatekeeper |
| Cloud identity (5.2) | Pod Identity per workload, never the node role | workload identity per workload | Workload Identity Federation for GKE with the GKE metadata server (always on in Autopilot); a dedicated node service account with minimal roles, never the Compute Engine default | plan |
| Cluster networking (5.4, 5.6) | private endpoint only, public access off (ADR D14); private nodes; network policy on | private cluster with API server VNet integration; private nodes; network policy on | private endpoint only, DNS-based endpoint off (ADR D14); private nodes, VPC-native; VPC flow logs and intranode visibility | plan |
| Authentication (5.5, 5.8) | IAM through access entries | Entra ID | Google identities; no client certificates | plan |
| Other (5.10) | | | no alpha clusters; Kubernetes dashboard off; GKE security posture on | plan |

## Runtime controls

- **Namespaces come from one component.** Admission can't require a
  namespace to hold objects created after it, so the catalog doesn't rely
  on it. A `k8s/namespaces` helmfile component creates each workload
  namespace in the stack's `namespaces` map (ADR D6) with:
  - the Pod Security labels: `enforce: restricted`, plus `warn` and `audit`
    at the same level;
  - the default-deny network policies and the DNS egress rule (D6);
  - the `default` service account with `automountServiceAccountToken:
    false`;
  - a `ResourceQuota` and `LimitRange` with catalog defaults the stack can
    raise;
  - the label Gatekeeper requires, so namespaces created any other way are
    denied.

  Namespaces are declared in stack config, so they are DRY across clouds
  like everything else. Gatekeeper denies a namespace whose `enforce` label
  is missing or below `restricted`, unless it is listed in
  `compliance/exceptions.yaml` (of the catalog's workload namespaces,
  only `velero`, at `baseline`; system namespaces are listed there too,
  and the adopter's agent namespaces in
  `compliance/exceptions.d/<adopter>.yaml`, D1, D6). Its
  audit reports any namespace that lacks the network policies.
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
- **Human access.** Each namespace in the stack's `namespaces` map names an
  owner group, which the cluster component grants namespace-scoped access:
  an EKS access entry scoped to the namespace, an Azure RBAC role
  assignment at the namespace's scope, or a RoleBinding to the Google Group
  on GKE. Each cluster also takes one break-glass group (`cluster-admin`),
  and an alert on the audit log fires whenever it is used. On EKS the deploy
  pipeline's role (`deploy_principal_arn`) is the only other principal with
  cluster-wide access, since it installs the cluster's own components. Membership of
  the groups is the adopter's, and access reviews are an adopter process
  (SOC 2 CC6.2, CC6.3).
- **Reaching a private API.** The endpoint is always private (ADR D14), so
  the adopter's pipeline runs the helmfile components from inside the
  network: a self-hosted runner in the VPC or VNet, a bastion or a VPN. On
  AKS, `az aks command invoke` also works, since it goes through Azure's
  management API. GKE's DNS-based endpoint is off, because it is reachable
  from the internet. The adopter guide covers the options.
- **External Secrets Operator** is installed by its own helmfile component
  and reads the cloud secret store through a namespaced `SecretStore`
  whose identity reads only that namespace's secrets (ADR D6). It is how
  Kopia's repository password reaches Velero (D12), and how adopters are
  expected to deliver secrets.
