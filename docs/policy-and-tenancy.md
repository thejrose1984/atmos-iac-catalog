# Policy enforcement and tenancy

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decision D6. The ADR records the decisions: one constraint library
delivered two ways, Gatekeeper failing closed on SOC 2 stacks, default-deny
network policy, one cluster per stack with soft isolation by namespace, and
explicit, expiring exceptions. This note keeps the reasoning and the
per-cloud detail. It can change as the components are built, but a change
that contradicts D6 needs a new ADR.

## Running the policy

`atmos catalog policy` runs every offline check (CI runs them through
`atmos catalog lint`):

| Check | What it fails |
|---|---|
| stack policy | a deployable component that breaks a rule in `stacks/schemas/opa/stack/`, or isn't wired to the policy |
| exceptions files | a malformed or expired entry in `compliance/exceptions.yaml` or `compliance/exceptions.d/*.yaml` |
| control catalog | a rule that doesn't cite a control and a criterion it supports, or a control with no rule and no plan for one |
| CIS mappings | an adopter's mapping that is malformed, incomplete or credits a rule that doesn't exist, or a cluster on the `cis-level1` profile with none for its cloud ([CIS note](cis-level1.md#turning-it-on)) |
| compliance matrix | a [`docs/compliance.md`](compliance.md) that is out of date; `atmos catalog matrix` rewrites it |

**Turning it on in a stack.** Import `mixins/policy` for the rules every stack
gets, or `mixins/compliance/soc2`, which includes it, for the SOC 2 profile.
Atmos then refuses a plan or apply that breaks a rule.

**Checking a plan.** Give the rules the plan as JSON, from either engine, and
the component's path under `components/terraform/` (such as `aws/eks`), which is
what exceptions name; the stack's name for the component can differ. The file
holds the plan's values in clear text, so keep it in a private directory and
delete it afterwards:

```bash
dir=$(mktemp -d)
atmos terraform generate planfile <component> -s <stack> --format json --file "$dir/plan.json"
./scripts/policy.sh plan <component-path> "$dir/plan.json"
rm -rf "${dir:?}"
```

`atmos catalog test` runs this on two fixtures on both engines: one that writes
a password through a write-only attribute, which passes, and one that passes it
in plain text, which must be refused.

**Adding a rule.** Write it as `deny contains msg if` with a `# METADATA` block
whose `custom.controls` names a control from `compliance/controls.yaml` and a
SOC 2 criterion it supports. Add a test, then run `atmos catalog matrix`. Don't
nest a lookup that can fail inside `not`: OPA then drops the rule instead of
failing the input.

## Choices in detail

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
  first-deployment checks (ADR D12). AKS Automatic's own deployment
  safeguards and baseline Pod Security stay on in every namespace, `velero`
  included, since with the host path off Velero's pods need nothing
  `baseline` refuses (ADR D12); the catalog's constraints are stricter.
  Enforcement is `deny` on stacks with a compliance profile and `warn`
  elsewhere. Rules that need other objects (a namespace's network policies,
  role bindings) use Gatekeeper's replicated data and run in audit, because
  admission can't see an object that doesn't exist yet; their audit results
  are the evidence (ADR D13), kept by the daily evidence snapshot (ADR D15).
- **Gatekeeper fails closed on SOC 2 stacks.** The Gatekeeper chart's
  validating webhook defaults to `failurePolicy: Ignore` (Gatekeeper's
  documentation, checked 2026-12-15), so while Gatekeeper is unreachable
  nothing is enforced, ADR D16's signature check included. SOC 2 stacks set
  `validatingWebhookFailurePolicy: Fail` and run Gatekeeper with at least
  three replicas spread across zones and a PodDisruptionBudget.
  `kube-system`, `gatekeeper-system` and the platform agents' namespaces,
  each listed in the exceptions files (the adopter's agents in
  `compliance/exceptions.d/<adopter>.yaml`, ADR D1), are excluded, so the
  cluster and Gatekeeper itself can always recover, and webhook errors
  raise an alert (ADR D15). Other stacks keep the default.
  On AKS Automatic the Azure Policy add-on manages its own Gatekeeper,
  whose failure policy the catalog can't set; its setting is a
  first-deployment check (ADR D12), and if it fails open that is a stated
  limitation on Azure.
- **Plan rules match typed resources** (`aws_eks_cluster`,
  `google_container_cluster`, and the azurerm resources around the AKS
  cluster). Owning the code means the resource shapes are known and stable.
  The AKS cluster itself is an `azapi_resource` (ADR D2), so its rules read the
  `body` at the pinned API version, and a test fails if the API version
  changes without the rules being reviewed.
- **Image-source rules don't assume a cache.** The Gatekeeper allowed-registries
  constraint takes its list from stack config. That list holds the upstream
  registries, plus the cache endpoint only when ADR D9 is turned on. Where an
  image comes from and whether it can be trusted are separate checks: ADR D16
  verifies digests and signatures whichever registry serves the image.
- **Default-deny network policy (CC6.6).** Each cluster component turns on
  NetworkPolicy enforcement: Auto Mode's network policy controller on
  EKS, Azure CNI Overlay powered by Cilium on AKS Automatic, and Dataplane
  V2 on GKE Autopilot. A Gatekeeper
  constraint requires every namespace outside the system namespaces to hold
  a default-deny `NetworkPolicy` for ingress and egress, so traffic is
  allowed only by explicit policies. The policies are created with the
  namespace by the `k8s/namespaces` component (ADR D13), together with a DNS
  egress rule to kube-dns, since egress is denied too; the constraint runs
  in audit and reports any namespace created another way. The catalog's own
  namespaces (`gatekeeper-system`, `velero`, `external-secrets`,
  `compliance-evidence`) get allow rules for what they need (the API
  server, and object storage or the cloud secret store). In the GKE 2.0.0
  benchmark this is a Level 2 item, and Level 1 asks only that the CNI
  enforces network policies; the
  mapping files record its level on each cloud (ADR D13).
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
  namespace is declared once in the stack's `namespaces` map (ADR D3), which
  both the cluster component and `k8s/namespaces` read:
  - **An owner group per namespace.** The cluster component grants it
    namespace-scoped access through the cloud's mechanism: an EKS access
    entry whose access policy is scoped to that namespace, an Azure RBAC
    role assignment at the namespace's scope, or a RoleBinding to the
    Google Group on GKE. There is no cluster-wide operator role.
  - **A secrets identity per namespace.** External Secrets Operator reads
    the cloud secret store through a namespaced `SecretStore` that
    `k8s/namespaces` creates in each namespace, using that namespace's
    service account (`serviceAccountRef`). The cluster component gives
    the service account a cloud identity that reads only that
    namespace's secrets: an IRSA role per namespace on AWS, limited to
    secrets named `<cluster>/<namespace>/*`. On EKS set each
    `namespaces.<name>.owner_group` to a different IAM role ARN. Each gets
    `AmazonEKSEditPolicy` scoped to that namespace. Reserve deploy and
    break-glass roles for cluster administration. In the Atmos stack,
    set `namespace_secrets_role_names` with the same namespace keys.
    Use distinct IAM role names of at most 64 characters, unique across
    the account (including clusters in other regions). For example, set
    `namespace_secrets_role_names: {red: acme-west-prod-red-eso}`.
    The cluster exports
    `namespace_secrets_role_arns` keyed by namespace. The future
    `k8s/namespaces` component must bind each role to the
    `external-secrets` service account in that namespace, with audience
    `sts.amazonaws.com`. Use the default Secrets Manager encryption key
    or arrange the required KMS decrypt permissions separately.

    On a new cluster, first deploy with empty `namespaces` and
    `namespace_secrets_role_names` maps so EKS and IAM assign the issuer
    and OIDC provider ARN. Then set both maps and generate a fresh full
    plan. Never clear the maps on an existing deployment to bootstrap it.
    That would remove existing grants and roles.

    For each stage, run `scripts/policy.sh plan aws/eks PLAN.json` on
    the saved plan's JSON and apply only the checked plan. The rule
    rejects unknown trust documents because a template cannot prove
    which subject and audience IAM will receive. After applying, check
    drift with `scripts/policy.sh replan aws/eks PLAN.json` on a new plan.

    The equivalent isolation uses a Key Vault per namespace on
    Azure, since Key Vault roles can't be limited to a name prefix (each
    vault needs its own private endpoint and DNS record (ADR D14), and purge
    protection keeps a removed namespace's vault and its name for 90 days
    (ADR D17)); and on
    GCP a Secret Manager grant to the namespace's Kubernetes service
    account with an IAM condition on the secret name. EKS Pod Identity
    tags each session with the pod's namespace (AWS documentation,
    checked 2026-12-16), but External Secrets Operator calls AWS from its
    own pod, so the tag would always name `external-secrets`; IRSA is
    used for this, which is why `aws/eks` keeps its OIDC provider. A
    Gatekeeper constraint denies `ClusterSecretStore`, since one store
    for the whole cluster would let any namespace that can create an
    `ExternalSecret` read every secret its identity reaches (CC6.1,
    CC6.3). Velero's store follows the same pattern in `velero`. Each
    cloud's store authentication is checked first in PR 6.
  - **A `ResourceQuota` and `LimitRange`** in every workload namespace,
    with catalog defaults a stack can raise, so one workload can't starve
    the others (A1.1).
  - **Gatekeeper rules:** a namespace without the label `k8s/namespaces`
    sets is denied, apart from the system and catalog namespaces, so
    namespaces come only from stack config; and route hostnames must be
    unique across namespaces, through a catalog-owned constraint, since
    there are no `Ingress` objects (ADR D14).
  - **A plan rule** fails a workload identity binding (a Pod Identity
    association, the `sub` condition in an IRSA role's trust policy, a
    federated credential's subject, a GKE principal) whose
    Kubernetes namespace and service account aren't a namespace the stack
    declares, so one namespace's workload can't take another's cloud
    identity.
  - **Network policy is enforced on every emulator,** so the in-cluster
    deny tests (PR 6) test it on all three
    ([evidence](adr/0001-evidence.md#network-policy-on-the-emulators-2026-12-15)).
- **Pod Security exemptions are explicit.** Velero backs up volumes with
  its CSI snapshot data mover and the node agent's `hostPath` turned off
  (ADR D12), so nothing in the `velero` namespace mounts the host. Its data
  mover pods must run as root (Velero's documentation, checked
  2026-12-15), which `restricted` refuses, so the namespace is labelled
  `baseline`, not `privileged`, and is excluded only from the Gatekeeper
  constraints that require a non-root user. That exemption is an entry in
  `compliance/exceptions.yaml` like any other, with the controls it
  affects. On emulator stacks only, CI's file-system backup mounts the
  host, which `baseline` refuses, so `velero` is `privileged` there, as its
  own entry (ADR D7). No other catalog workload namespace is exempt. Platform system
  namespaces, `gatekeeper-system` and the adopter's agent namespaces (ADR
  D15) are exempt too, each as its own entry with an owner and the
  controls it skips, the adopter's agent namespaces in
  `compliance/exceptions.d/<adopter>.yaml` (ADR D1); Gatekeeper, Pod
  Security and the signature check take their exclusions only from those
  files.
- **Accepted gaps go in `compliance/exceptions.yaml`** (the catalog's) or
  `compliance/exceptions.d/<adopter>.yaml` (an adopter's, ADR D1), with an owner,
  the controls affected and an expiry date of at most one year. A CI rule
  reads both and fails on expired or malformed entries.
