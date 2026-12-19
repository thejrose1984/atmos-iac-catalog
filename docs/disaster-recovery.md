# Disaster recovery design

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decision D12. The ADR records the decisions: HA by default, recovery by
rebuilding the cluster from its stack and restoring with Velero, protected
backups, restore drills and the policy rules. Regional failover is built in
forks (ADR D1). This note records how the components meet them.
It can change as the components are built, but a change that contradicts D12
needs a new ADR. The runs this design relies on are in
[the evidence file](adr/0001-evidence.md).

## High availability

- **Control plane:**
  - EKS's control plane is managed across zones; nothing to configure.
  - AKS Automatic includes the uptime SLA.
  - GKE Autopilot clusters are regional.
- **Compute:** the platform places nodes across the network's zones, using
  every zone's subnets, and replaces, patches and upgrades them. AKS and
  GKE get maintenance windows; EKS Auto Mode's node replacement is bounded
  by its disruption settings and the workloads' PodDisruptionBudgets.
- **Workloads:** Gatekeeper (ADR D6) requires a PodDisruptionBudget and zone
  topology spread for workloads with more than one replica, using
  `gatekeeper-library` templates where they exist and catalog-owned templates
  where they don't.

## Recovery targets and state

- **Recovery targets are the adopter's.** The catalog sets no RTO or RPO.
  It exposes the backup schedule and retention (`backup.schedule`, daily by
  default, and `backup.ttl`, 30 days, ADR D3), and the RPO the backups give is the
  schedule's interval plus the time the bucket takes to copy them to the
  other region. The restore drill records how long each phase took, so
  the adopter can measure its RTO.
- **State must survive too.** Rebuilding needs Terraform state. Each region's
  stacks keep state in a backend in their own region, so losing the primary
  region doesn't block applying the DR stack. Backends are versioned and
  replicated to the other region, so the primary's state isn't lost either.

## Velero

### Identity

Velero authenticates through workload identity, with no static keys. The
cloud side is Terraform in `<cloud>/backup-storage`, next to the bucket it
grants access to:

| | AWS | Azure | GCP |
|---|---|---|---|
| Mechanism | EKS Pod Identity (IRSA also works) | AKS workload identity | Workload Identity |
| Created by `<cloud>/backup-storage` | the IAM role and its Pod Identity association | the user-assigned identity, its federated credential for `velero/velero`, and the `Storage Blob Data Contributor` assignment | the bucket grant for the cluster's Kubernetes principal |
| Enabled by the cluster component | Pod Identity, which Auto Mode includes | the AKS OIDC issuer and workload identity | the GKE workload pool |

Pod Identity is the AWS default: Auto Mode includes its agent, a role needs
no trust policy per cluster, and it passed with Velero under IAM enforcement
on Floci. `aws/eks` still creates the cluster's IAM OIDC provider, so IRSA
stays available to workloads that need it and to forks that add Fargate,
which has no Pod Identity.

### Velero's permissions

Velero's identity gets object access only, never the bucket's configuration,
so it can't change the lock, the versioning or the soft-delete policy:

- **AWS:** `GetObject`, `PutObject`, `DeleteObject`, `AbortMultipartUpload`
  and `ListMultipartUploadParts` on the bucket's objects, and `ListBucket` on
  the bucket. These are the S3 actions in the Velero AWS plugin's
  documentation. The EC2 snapshot actions are left out, since volumes use
  the data mover or file-system backup.
- **Azure:** `Storage Blob Data Contributor` on the backup container.
- **GCP:** `roles/storage.objectAdmin` on the bucket, not
  `storage.buckets.update`, so a compromised Velero can only make deletes
  that soft delete keeps.

### Volume data

Persistent volumes are backed up with Velero's CSI snapshot data mover
(the `EnableCSI` feature), which copies volume data into the backup bucket.
A plain CSI snapshot stays in its own region and wouldn't survive losing
it. Each cloud's disk CSI driver gets a VolumeSnapshotClass for Velero.
On EKS Auto Mode, which has no snapshot controller, the catalog installs
one once the cluster has nodes (ADR D2), and the VolumeSnapshotClass uses the Auto Mode
driver, `ebs.csi.eks.amazonaws.com`; snapshot support on AKS Automatic and
Autopilot is a first-deployment check.
The node agent still runs, because it hosts the data mover's controllers,
but with `--node-agent-disable-host-path`: Velero's v1.19 documentation
(checked 2026-12-16) says only file-system backup needs the pod-volume
`hostPath`. Where a cluster has no CSI snapshot support, as on the
emulators, Velero's
file-system backup (Kopia, through the node agent's `hostPath`) is used
instead.

### The `velero` namespace's exemptions

With the host path off, neither the node agent nor the data mover pods
mount the host or run privileged. The data mover pods run as root, which
Velero's documentation says they need to restore volume data and
metadata, so the namespace is labelled `baseline` and excluded only from
the non-root constraints (ADR D6):

- **GKE Autopilot:** no allowlist is needed, since the allowlist exists for
  privileged containers and write-mode `hostPath` volumes. If Autopilot
  refuses the pods anyway, the fallbacks are a customer-owned allowlist,
  which the adopter's organization administrator enables through the
  `container.managed.autopilotPrivilegedAdmission` organization policy
  (allowlist paths can change only from GKE 1.35), and then Backup for GKE
  for volume data. Each is an exception with an owner and an expiry.
- **AKS Automatic:** no exclusion is planned. The deployment safeguards
  and baseline Pod Security stay on in `velero`, since the pods need
  nothing `baseline` refuses. If a safeguard still refuses them at first
  deployment, excluding `velero` is an entry in `compliance/exceptions.yaml`
  naming the safeguards it skips, with an owner and an expiry, and ADR D6
  lists it. An exclusion covers the whole namespace for every safeguard,
  so it is the last resort.
- **EKS Auto Mode:** no platform exemption is expected; only the catalog's
  own Pod Security label and constraints apply.
- **Emulators:** CI uses file-system backup, so the node agent mounts the
  host, and Pod Security `baseline` refuses any `hostPath`. The emulator
  stacks label `velero` `privileged`, as an entry in
  `compliance/exceptions.yaml` limited to emulator stacks, and a stack
  rule keeps `baseline` on every other stack. CI therefore doesn't test
  Velero under the production label (ADR D7).

None of this is proven yet, because the emulators don't apply the
platforms' restrictions (ADR D7). Each is a first-deployment check, and so
is the node-agent security context in the pinned Velero chart.

The order of the GKE fallbacks, as ADR D12 sets it:

- **Fallbacks on GKE, in order,** each an exception with an owner and an
  expiry: a customer-owned allowlist that the adopter's organization
  enables; then Backup for GKE for volume data. Backup for GKE is the
  weaker fallback: a second restore procedure on one cloud, and Google
  warns that a restore can fail when the disk's key isn't in the
  backup's region, which ADR D17's per-region disk keys make likely in a
  cross-region rebuild.

### Kopia's repository password

Kopia encrypts volume data with the password in the
`velero-repo-credentials` secret, and Velero fills it with the fixed value
`static-passw0rd` when none is set (`pkg/repository/keys/keys.go` in Velero
1.19). With the default, the encryption protects nothing. With a password
that exists only in the lost cluster, the DR cluster can't read the backups.

The Velero component therefore requires a generated password kept in AWS
Secrets Manager, Key Vault or Secret Manager, replicated to the DR region, and
synced into `velero-repo-credentials` by External Secrets Operator (ADR D13)
before Velero starts, through a `SecretStore` in the `velero` namespace whose
identity reads only that namespace's secrets (ADR D6). A stack-layer rule
fails a SOC 2 stack that doesn't name it. `<cloud>/backup-storage` generates
the password with an ephemeral `random_password` and writes it through the
secret version's write-only attribute, so it never enters Terraform state (ADR
D17). A restore into a second cluster doesn't prove this, since both clusters
can share the default.

### Alerts

The Velero component ships Prometheus alert rules on Velero's metrics:

- a schedule's latest backup isn't `Completed` within its interval plus a
  grace period. This one is needed because a backup can retry forever
  without failing: under a GCS bucket retention policy, one stayed in
  `FinalizingPartiallyFailed`
  ([evidence](adr/0001-evidence.md#immutability-with-velero-on-floci-gcp-2026-12-15));
- a backup ends `PartiallyFailed` or `Failed`;
- the backup storage location is `Unavailable`.

The rules are evaluated by each cloud's managed Prometheus and routed to
the stack's `alert_destination` (ADR D15).

## Backup storage (`<cloud>/backup-storage`)

### Location

The bucket is replicated to, or located in, a region other than the
cluster's: S3 cross-region replication, Azure geo-redundant storage, or a
GCS dual-region or multi-region bucket. On AWS the replica bucket has its
own versioning and Object Lock. Replication copies delete markers only if
configured to, and the component leaves that off, so a delete in the
primary never hides objects in the replica.

### Protection

Backups are protected for their retention period, so ransomware or a
mistaken delete can't remove them for good. Velero overwrites each backup's
`velero-backup.json` when it finalizes the backup, and Kopia deletes and
rewrites blobs in normal operation, so the control must keep old versions
rather than refuse writes:

- **AWS:** S3 Object Lock in **compliance** mode, which needs versioning. An
  overwrite becomes a new version, and a delete adds a delete marker.
  Governance mode is not used: anyone with `s3:BypassGovernanceRetention`
  can remove it.
- **Azure:** version-level immutability (versioning on), with the policy
  **locked**; an unlocked policy can be removed. Container-level time-based
  retention refuses overwrites and deletes, so it can't be used.
- **GCP:** soft delete at its 90-day maximum. A bucket retention policy
  refuses overwrites and deletes, which breaks Velero and Kopia, and GCS has
  no per-version lock that Velero or Kopia sets. Soft delete isn't WORM
  storage: recovery is a manual roll-back (below). Google's documentation
  (checked 2026-12-15) says no one can purge a soft-deleted object early,
  and shortening or disabling the policy doesn't shorten objects already
  soft-deleted; deleting the bucket soft-deletes it too.

On GCP two gaps remain. `gcp/backup-storage` closes the second; the first
needs the adopter's organization:

- **The soft-delete duration can be set to 0** by anyone with
  `storage.buckets.update`, and later deletes are then permanent. The
  adopter enforces the organization policy
  `constraints/storage.softDeletePolicySeconds` at the organization or
  folder, allowing only `7776000` (90 days), and keeps
  `orgpolicy.policyAdmin` away from the people who run the backup project.
  A project-level policy alone wouldn't stop the project's own admins, and
  an adopter with no Google Cloud organization can't set the policy at all
  (ADR D14). The component can't set or see it, so a SOC 2 stack sets
  `soft_delete_org_policy_enforced: true` to state that the policy is in
  place, for the adopter's auditor to check; without an organization, the
  stack takes an exception accepting that a project admin can turn soft
  delete off.
- **Deleting the project** keeps soft-delete buckets only for the project
  recovery window if that is shorter than the soft-delete duration, and
  Google fully deletes a deleted project after 30 days. The component puts
  a lien on the backup project, which blocks deletion "until an
  Organization Administrator or Project Owner removes the lien" (Resource
  Manager docs, checked 2026-12-15). A lien stops accidents, not a
  malicious owner, so the backup project's owners are kept to a small group
  separate from the people who run the clusters.

During an incident, pausing hard deletions on the GCS bucket keeps
soft-deleted objects past their retention duration.

### Retention and cost

Velero deletes expired backups (30 days by default) and Kopia maintenance
deletes unreferenced blobs, but under these controls nothing is freed until
the protection ends. So on AWS and Azure the lock period equals the backup
TTL, and:

- **AWS:** a lifecycle rule expires noncurrent versions and removes expired
  delete markers once the Object Lock period has passed.
- **Azure:** a lifecycle management rule deletes previous versions once the
  immutability period has passed.
- **GCP:** GCS deletes soft-deleted objects at the end of the 90-day
  window, whatever the TTL, so up to 90 days of deleted data is billed. The
  component documents that cost.

### Encryption

Backups include Kubernetes Secrets, so they are encrypted with a key that
remains usable when the primary region is lost: an AWS multi-region key, a
Cloud KMS multi-region key ring, or a Key Vault in the DR region. Access is
limited to Velero's identity and the operators who restore.
The keys rotate automatically every `kms_rotation_days`, which
`<cloud>/backup-storage` takes like the cluster components (ADR D3, D17).
Earlier key versions stay enabled, because backups written under them must
still decrypt until their retention ends. Destroying the key would make
locked backups unreadable, so each key has its cloud's longest deletion
window (30 days on AWS KMS, 90-day soft delete with purge protection in Key
Vault, 30 days or more on Cloud KMS), and scheduling its deletion raises an
alert (ADR D15, D17).

## Restore runbooks

AWS and GCP have a restore runbook each; Azure's isn't written yet (below).
Recovering a backup that was deleted, whether by mistake or by an attacker,
is too fiddly for prose alone, so each runbook calls a script that the CI
test runs.

A Kopia delete writes new index and manifest blobs, so restoring Velero's
objects alone gives `snapshot not found`. Recovery rolls Kopia's prefix back
to just before the delete:

- **AWS:**
  1. Remove the delete markers the delete created.
  2. Hide the blobs Kopia wrote at delete time (its `_log`, `q`, `s` and
     `xn0_` blobs from that session) with delete markers of their own.
  3. Restart Velero and its node agent on the restoring cluster, so Kopia
     drops its cached indexes.
- **GCP:** undelete the soft-deleted objects, and delete the blobs written
  at delete time.
- **Azure:** not yet written, since floci-az can't run versioning or
  immutability (see [What CI can't prove yet](#what-ci-cant-prove-yet)).
  Until the runbook and its script exist and the CI test runs them, a
  SOC 2 stack on Azure needs an exception for A1.3 recovery, with an owner
  and an expiry (ADR D12).

## Restore drills

The Velero component ships the drill as a script:

1. Restore the latest backup of each protected namespace into a temporary
   cluster built from the stack in another region, or into a temporary
   namespace of an existing cluster.
2. Check the workload's own health probe.
3. Record the result, the backup's age, and how long the apply, the
   cluster's readiness and the restore each took, which gives the adopter a
   measured RTO.
4. Clean up.

The `soc2` profile requires a drill schedule (quarterly by default), and the
adopter keeps the records for the audit period, for example in the backup
bucket under its own retention.

## Building regional failover in a fork

The catalog ships no warm standby cluster, DNS failover or recovery
targets (ADR D1, D12). A fork that needs them builds them in its own paths,
starting from a second deploy stack with another `environment` that runs
all the time. These facts were checked on 2026-12-15:

- **The RPO the backups give** is the backup interval plus replication
  lag. S3 Replication Time Control has a 15-minute SLA, GCS turbo
  replication targets 15 minutes, and Azure geo-replication has no SLA.
- **Failover uses private DNS,** since nothing may be public (ADR D14):
  - **AWS:** Route 53 failover records work in private hosted zones.
    Route 53's private endpoint health checks run from inside the VPC and
    check a private address directly, and a health check on a CloudWatch
    alarm is the older way. The private endpoint check was announced in
    late 2026, so confirm it in the fork's region.
  - **GCP:** Cloud DNS failover and geolocation policies health-check
    internal load balancers, including the `gke-l7-rilb` Gateway's, in
    private zones, using the load balancers' own health checks.
  - **Azure:** private DNS has no health-checked failover. Traffic Manager
    can't probe private addresses, and Front Door is a public edge, so a
    fork changes the Private DNS record with a script, run by hand or by
    its alerting.
- **Short TTLs on the failover records** (60 seconds, for example) count
  toward the RTO, and the fork's drills should include a failover.

## Decommissioning a cluster

The protections in this note and in ADR D15 and D17 exist to stop deletes,
so taking a cluster out of service is a series of reviewed changes spread
over the retention periods, not one `atmos terraform destroy`. Each step
is an apply with its approval, so `atmos catalog evidence` (a later PR) will
record it like any other change (ADR D15), and those records are the disposal
evidence C1.2 asks for. CI never runs this procedure: the emulators are discarded with the
runner instead (ADR D7). The order:

1. **Decide what must be kept.** If the workloads' data has to outlive the
   cluster, take a final Velero backup; it stays restorable for
   `backup.ttl`. Audit logs and evidence are kept anyway (step 5).
2. **Turn off deletion protection** with a reviewed change that sets
   `deletion_protection: false` on the stack, which also removes the AKS
   `CanNotDelete` lock. SOC 2 stacks require `true`, so the change carries
   an entry in the adopter's `compliance/exceptions.d/<adopter>.yaml` (ADR
   D1) with an owner and an expiry.
3. **Empty the cluster, then destroy it and its network.** First delete
   the workload namespaces and the Gateways, so the CSI driver deletes the
   volumes and the controllers delete the internal load balancers. On EKS
   and GKE, deleting a cluster leaves behind volumes created through PVCs
   and load balancers created by controllers, and a leftover load balancer
   blocks the network's destroy. On AKS, deleting the cluster deletes its
   node resource group with whatever is in it. Then run `atmos terraform
   destroy` in reverse dependency order. The helmfile components
   (Gatekeeper, Ratify, Velero and the rest) live in the cluster and go
   with it.
4. **Destroy the backup storage when its lock ends,** `backup.ttl` after
   the last backup:
   - **AWS:** Object Lock in compliance mode keeps every version until its
     retention date, in the replica too; the lifecycle rules empty both
     buckets after that, and only then can they be destroyed.
   - **Azure:** blobs under the locked version-level policy can't be
     deleted until their immutability period passes, so the container and
     storage account go after it. Whether Azure refuses to delete the
     storage account itself before then is to be confirmed against
     Microsoft's documentation in PR 8.
   - **GCP:** an owner of the backup project removes the lien. Deleting the
     bucket soft-deletes it, and its objects stay for the 90-day window.
5. **Keep the evidence storage until `audit_log_retention_days` ends**
   (365 by default). It is the audit record for the period the cluster ran,
   so it outlives the cluster by design, and the stack keeps the evidence
   and log-export components until then. Exported audit logs follow the
   same retention.
6. **Delete the keys last.** Schedule each key's deletion only after
   everything it encrypts is gone: the cluster keys after step 3, the
   backup keys after step 4, the evidence keys after step 5. Each deletion
   waits out its window (30 days on AWS KMS, 30 days or more on Cloud KMS)
   and raises the key-deletion alert (ADR D15), which the on-call person
   matches to the change. In Key Vault, purge protection keeps a deleted
   vault and its keys for the 90-day soft-delete period, and the vault's
   name can't be reused until then. A deleted key makes any leftover copy
   of the data it encrypted unreadable, such as a snapshot or a replica.
7. **Destroy the state backend last of all,** once no component still has
   state in it.

## First-deployment checks

Some of this design can only be proven in a real cloud, which the catalog
never touches. The adopter guide lists these checks, and each adopter runs
them on its first deployment and after each platform change it is told
about:

- Velero's node agent and data mover pods, with the host path off,
  under each platform's admission rules, the pinned chart's security
  context, and CSI snapshot support on AKS Automatic and Autopilot (ADR
  D12);
- Gatekeeper on GKE Autopilot, and the Azure Policy delivery of the
  constraint library on AKS Automatic with its webhook failure policy
  (ADR D6);
- AKS Automatic with a StandardV2 NAT gateway on a custom virtual network
  (ADR D11);
- AKS Automatic created with a disk encryption set, and the CMEK
  StorageClass on GKE Autopilot (ADR D17);
- the Defender for Containers sensor on AKS Automatic (ADR D15);
- Ratify's signature check through a custom Azure Policy definition on AKS
  Automatic, and Ratify's high-availability setup on each platform (ADR
  D16);
- the providers' node-configuration statements behind the CIS node items
  (ADR D13).

The catalog records what adopters report, with dates, in the adopter guide.

## Policy rules

**Enforced by policy.** On SOC 2 stacks, rules cite A1.2 (backup and recovery
infrastructure) and A1.3 (recovery testing):

- the stack layer requires `zone_count >= 3`, the `standard` profile,
  `backup.enabled`, a backup location outside the cluster's region, a
  named Kopia repository password secret, `soft_delete_org_policy_enforced`
  on GCP and, on Azure until its runbook exists, the A1.3 exception;
- the plan layer checks resource shapes: Auto Mode on, the AKS Automatic
  SKU, Autopilot on, NAT that survives a zone (one gateway per zone on AWS,
  a StandardV2 gateway on Azure, Cloud NAT on GCP), and, on the backup
  bucket, replication plus the cloud's protection: Object Lock in
  compliance mode on AWS, a locked version-level immutability policy on
  Azure, and 90-day soft delete with *no* retention policy on GCP. State
  backends need versioning, and the same rule applies to them: a GCS
  retention policy on a state bucket would refuse the state overwrite
  every `apply` makes.

## The CI recovery test

The emulator job:

1. backs up a workload, including a persistent volume, from one k3s cluster
   to the emulator's object storage;
2. restores it into a second cluster and checks the data;
3. deletes the backup with `velero backup delete` and runs Kopia
   maintenance;
4. recovers the deleted backup with the restore runbook's script, and
   restores it again.

Steps 3 and 4 run on every emulator that supports the cloud's protection:
today Floci and floci-gcp.

The emulators provision volumes with k3s's local-path provisioner and offer
no CSI snapshots, so the test uses file-system backup, not the data mover
(PR 8 tries the CSI hostpath driver on k3s to cover the data mover too).
Velero skips `hostPath` volumes, but local-path v0.0.35 (the version k3s
bundles) created `local` volumes, which Velero backed up. The test still
asserts that every volume has a completed pod volume backup with data, so a
provisioner change can't make it pass while backing up nothing.

### Per emulator

| | Floci (AWS) | floci-az | floci-gcp |
|---|---|---|---|
| Object store and Velero setting | S3, `s3Url` + `s3ForcePathStyle` | Blob, `storageAccountURI` + `useAAD=true` + `caCert` | GCS at Google's own host name; no `storeEndpoint` |
| Velero's credentials in CI | EKS Pod Identity or IRSA (both proven, with IAM enforcement on); no keys | AKS workload identity, no keys; floci-az doesn't check the federated credential ([#990](https://github.com/floci-io/floci-az/issues/990)) or role assignments ([#993](https://github.com/floci-io/floci-az/issues/993)) | Workload Identity Federation for Kubernetes (`external_account` file, projected token) with direct bucket access, under IAM enforcement; no keys |
| Pods reach the emulator | by IP or container name (Floci's embedded DNS) | by IP; by Azure's own host names through a CoreDNS override | by IP; by Google's own host names through a CoreDNS override |
| Kopia repository | works through `s3Url` | works through `storageAccountURI` | Kopia's GCS backend has no endpoint setting; it reaches floci-gcp through the DNS override. `STORAGE_EMULATOR_HOST` also works but sends no credentials, so it fails under IAM enforcement |
| Immutability control enforced by the emulator | yes: Object Lock compliance mode refused a version delete, and Velero and Kopia ran on a locked bucket | no: blob immutability policies return 501 Not Implemented ([#988](https://github.com/floci-io/floci-az/issues/988)) | objects: yes, soft delete behaves as GCS documents. Buckets: no, a deleted bucket is gone for good ([#971](https://github.com/floci-io/floci-gcp/issues/971)). A retention policy is enforced too, but breaks Velero |
| Default storage class | off, as on EKS; CI sets `FLOCI_SERVICES_EKS_DEFAULT_STORAGE_CLASS=true` | local-path | local-path |

### What the emulator stacks need

These settings live only in the emulator stacks (ADR D7). Production stacks
use workload identity and the real endpoints.

- **Floci:**
  - `FLOCI_TLS_ENABLED=true`. Without TLS, Floci installs no Pod Identity
    or IRSA webhook.
  - `FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true`. It is off by default,
    so an under-privileged role would pass.
  - The IAM OIDC provider that `aws/eks` creates.
- **floci-az:**
  - `FLOCI_AZ_TLS_ENABLED=true`, `FLOCI_AZ_TLS_PUBLIC_HOSTS=true` and
    `FLOCI_AZ_PARITY_OVERRIDES_STRICT_STORAGE_ACCESS=true`.
  - A CoreDNS override (k3s `coredns-custom`) resolving
    `login.microsoftonline.com` and `<account>.blob.core.windows.net` to
    floci-az. Velero can't skip Microsoft's authority check, and per-pod
    `hostAliases` don't reach the pods Velero starts per volume.
  - Velero's location set to `useAAD=true`,
    `storageAccountURI=https://<account>.blob.core.windows.net` and
    floci-az's CA as `caCert`.
  - The client ID, tenant, authority host and projected token that the
    Azure workload identity webhook would inject, because floci-az drops
    the cluster's workload identity settings
    ([#990](https://github.com/floci-io/floci-az/issues/990)).
- **floci-gcp:**
  - `FLOCI_GCP_SERVICES_IAM_AUTHORIZATION_MODE=enforce` and
    `FLOCI_GCP_TLS_ENABLED=true`.
  - A CoreDNS override resolving `storage.googleapis.com`,
    `sts.googleapis.com`, `iamcredentials.googleapis.com` and
    `oauth2.googleapis.com` to floci-gcp, with floci-gcp's CA in the Velero
    pods through `SSL_CERT_FILE`. Neither `storeEndpoint` nor
    `STORAGE_EMULATOR_HOST` is set: with the latter, Google's Go client
    sends no credentials.
  - Workload Identity Federation for Kubernetes: a pool with one OIDC
    provider per cluster, an `external_account` credential file, the
    projected token's audience set to the provider, and direct bucket
    access for the cluster's Kubernetes principal. floci-gcp has no GKE
    metadata server
    ([floci-gcp#973](https://github.com/floci-io/floci-gcp/issues/973)) and
    refuses the scope Kopia asks for when impersonating a service account
    ([floci-gcp#970](https://github.com/floci-io/floci-gcp/issues/970)).
- **All three:** no internet access from the clusters, with images
  preloaded (ADR D7).

### Rollout

All three legs are expected to become required (ADR D7).

- The floci-az leg can't test backup protection or recovery from a deleted
  backup until floci-az implements blob versioning and soft delete
  ([floci-io/floci-az#991](https://github.com/floci-io/floci-az/issues/991))
  and then version-level immutability
  ([floci-io/floci-az#988](https://github.com/floci-io/floci-az/issues/988)).
  Until then those checks are exceptions with an expiry.
- The floci-gcp leg can't test recovering a deleted bucket until
  [floci-io/floci-gcp#971](https://github.com/floci-io/floci-gcp/issues/971)
  is fixed.

### What CI can't prove yet

The plan-layer rules (ADR D6) still check these settings, but they are
proven only in adopters' clouds:

- **Velero on Azure against version-level immutability, and recovery from a
  deleted backup there.** floci-az stores the blob versioning and
  soft-delete settings but doesn't run them (checked 2026-12-15): an
  overwrite keeps no previous version, a delete is permanent and Undelete
  Blob is `501`. Versioning
  ([#991](https://github.com/floci-io/floci-az/issues/991)) comes first;
  immutability itself is
  [#988](https://github.com/floci-io/floci-az/issues/988).
- **Velero through GKE's own workload identity** (the metadata server).
  floci-gcp has none, so CI uses federation
  ([floci-gcp#973](https://github.com/floci-io/floci-gcp/issues/973)).
- **Velero's Azure role assignment.** floci-az doesn't evaluate roles
  ([#993](https://github.com/floci-io/floci-az/issues/993)).
- **Velero impersonating a service account on GCP.** floci-gcp refuses
  Kopia's scope ([floci-gcp#970](https://github.com/floci-io/floci-gcp/issues/970)).
- **The Azure federated credential's trust check.** floci-az doesn't verify
  it ([#990](https://github.com/floci-io/floci-az/issues/990)).
- **Cross-region replication.** Each emulator has one local store.
- **Snapshot behavior.** No emulator offers CSI snapshots.
