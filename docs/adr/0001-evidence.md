# ADR 0001 evidence: checks and emulator runs

The checks behind [ADR 0001](0001-multi-cloud-secure-kubernetes.md), with
what was run and what came back. The ADR records the decisions; this file
records why each one is believed to work. Entries are dated and never
rewritten: a later run that changes a result gets a new entry, and the ADR
links the one it relies on. Unless an entry says otherwise, runs used the
emulators' `latest` images on the date given, on Docker Desktop for macOS.
None of this is SOC 2 evidence for an adopter (D12); it shows the catalog's
code and CI design work.

## Backup and restore on all three emulators (2026-12-15)

The D12 test ran on Floci, floci-az and floci-gcp with Velero 1.19.0 and its
plugins at 1.14.5: one k3s cluster backed up a workload with a persistent
volume to the emulator's object storage, and a second cluster restored it.
Volume data written before the backup came back identical on all three.

## Workload identity on Floci (2026-12-15)

Velero ran keyless on Floci through both EKS mechanisms. In one cluster, Pod
Identity (the `eks-pod-identity-agent` add-on plus an association for
`velero/velero`) backed up a namespace. In a second cluster, IRSA (the
service-account `eks.amazonaws.com/role-arn` annotation) restored it with
identical volume data. Floci's webhook gave credentials to both the Velero
server and its node agent, so Kopia used them too. Floci enforced the IRSA
trust policy: a token for another service account was refused. What the
emulator stacks need:

- `FLOCI_TLS_ENABLED=true`. Without TLS, Floci doesn't install the
  mutating webhook, and pods get no credentials.
- An IAM OIDC provider for the cluster's issuer, created explicitly as on
  real AWS. `aws/eks` creates it, so CI exercises that code.
- `FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true`. It is off by default, and
  without it Floci doesn't evaluate role permission policies, so a role
  with too few permissions would still pass. Floci doesn't check the
  `test` key that CI's own calls use, so only the roles the pods assume
  are checked.

## IAM enforcement on Floci (2026-12-15)

With enforcement on, the same backup (Pod Identity) and restore (IRSA)
passed with identical volume data. Velero's role had only these S3
permissions, no `s3:*`: `GetObject`, `PutObject`, `DeleteObject`,
`AbortMultipartUpload` and `ListMultipartUploadParts` on the bucket's
objects, and `ListBucket` on the bucket. These are the S3 actions from the
Velero AWS plugin's docs; the EC2 snapshot actions are left out, because
Velero uses file-system backup. Floci evaluated the policy for both pods:

- Without `s3:PutObject`, the backup failed with `AccessDenied` for the
  assumed Pod Identity session, in the Velero server and in Kopia.
- Without `s3:ListBucket`, the IRSA cluster's backup storage location
  became `Unavailable` with `AccessDenied`.

The run shows these permissions are enough, not that each is needed:
`DeleteObject` and the two multipart actions are used only to delete a
backup, for Kopia maintenance and for large uploads, which the spike didn't
do. The CI test for D12 also deletes a backup and runs Kopia maintenance, so
a missing permission there fails too.

## Workload identity on floci-az (2026-12-15)

Velero ran keyless on floci-az: one AKS cluster backed up a namespace and a
second restored it with identical volume data, Kopia included. Velero's
workload identity credential exchanged a projected service-account token at
floci-az's Entra, and Blob, with strict storage access on, accepted the
resulting token and refused a request with no token or a forged one. What
floci-az doesn't emulate, tracked in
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
- **Role assignments (checked 2026-12-15).** floci-az stores role assignments
  but never evaluates them, as its RBAC docs say
  ([floci-io/floci-az#993](https://github.com/floci-io/floci-az/issues/993)).
  With strict storage access on, a token for a service principal with no role
  assignment created a container and wrote, read and deleted a blob; only a
  request with no token was refused (`401`). So the test that fails Velero for a
  missing permission, which passes on Floci (`AccessDenied`) and floci-gcp
  (`403`), can't fail on floci-az: a wrong or missing `Storage Blob Data
  Contributor` assignment is caught only by the plan-layer rules (D6) and in an
  adopter's subscription.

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
  registries during the spikes. How CI cuts internet access and preloads
  images is in "No internet access for emulator clusters" below.

## Workload identity on floci-gcp (2026-12-15)

floci-gcp stores a GKE cluster's `workloadIdentityConfig.workloadPool` but
doesn't run GKE's metadata server, which is what Velero uses on real GKE
([floci-io/floci-gcp#973](https://github.com/floci-io/floci-gcp/issues/973)).
Checked 2026-12-15 on a cluster with the node pool's `GKE_METADATA` mode:
from a pod using a Kubernetes service account annotated with
`iam.gke.io/gcp-service-account`, `metadata.google.internal` doesn't
resolve, `169.254.169.254` times out, and floci-gcp's Compute metadata
endpoint answers `404` because it serves only Compute instances, which it
identifies by caller address. The emulator stacks use Workload Identity
Federation for Kubernetes instead: a pool with one OIDC provider per cluster
(the cluster's issuer and its JWKS inline), and an `external_account`
credential file that exchanges the pod's projected token at STS. With IAM
enforcement on, one cluster backed up a namespace and a second restored it
with identical volume data, Kopia included. floci-gcp checked the trust
chain:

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
floci-gcp's `generateAccessToken` accepts only the `devstorage.read_write`
and `cloud-platform` scopes, and Kopia asks for `devstorage.full_control`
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
- No outbound route from the clusters, with images preloaded (see "No
  internet access for emulator clusters" below).

## Immutability with Velero on floci-gcp (2026-12-15)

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

## Immutability with Velero on Floci (2026-12-15)

The bucket had versioning and Object Lock in compliance mode with a one-day
default retention. Backup completed with no errors or warnings, Kopia
included; finalizing wrote a second version of `velero-backup.json`, and
each version carried `COMPLIANCE` retention. The second cluster restored the
backup with identical data. `velero backup delete` added 15 delete markers
and removed no version, and deleting a locked version was refused, with or
without `--bypass-governance-retention`. Recovery has the same shape as on
GCP, and the AWS restore runbook covers it:

1. Remove the delete markers the delete created.
2. Hide the blobs Kopia wrote at delete time (its `_log`, `q`, `s` and
   `xn0_` blobs from that session) with delete markers of their own.
3. Restart Velero and its node agent on the restoring cluster, so
   Kopia drops its cached indexes.

The second cluster then restored the deleted backup with identical data.
Unlike GCS soft delete, no one can remove the locked versions before the
retention period ends.

## No internet access for emulator clusters (2026-12-15)

Checked for D7 with `floci/floci`, `floci/floci-az` and `floci/floci-gcp`
(`latest`), one cluster each: an EKS cluster on Floci (k3s v1.36.0), and an
AKS cluster on floci-az and an Autopilot GKE cluster on floci-gcp (both k3s
v1.37.2).

- **Online first.** Each node pulled its system images from Docker Hub as
  k3s started: `rancher/mirrored-pause`, `rancher/mirrored-coredns-coredns`
  and `rancher/mirrored-metrics-server` on all three, plus
  `rancher/klipper-helm` and `rancher/local-path-provisioner` on floci-az
  and floci-gcp. The tags differ by k3s release (pause 3.6 and CoreDNS
  1.14.2 on v1.36.0; pause 3.10.2 and CoreDNS 1.14.7 on v1.37.2), so
  preloading only the workload images is not enough.
- **A Docker `--internal` network doesn't work.** With the emulators and
  their clusters on one, the floci-az and floci-gcp k3s containers exited:
  `no default routes found in "/proc/net/route"`. Floci and floci-gcp also
  attached their k3s containers to `bridge`, and Floci to a VPC network it
  created, both with internet access; disconnecting them while the cluster
  started made Floci recreate the container.
- **A firewall rule does.** On an ordinary user-defined network, a
  `DOCKER-USER` rule sent container traffic to a chain that returned for
  10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16 and rejected everything
  else. In the check it matched the test network's subnet and each k3s
  container's other addresses, so other containers on the machine were
  unaffected; in CI it can match all container traffic. With the rule in
  place before the emulators started:
  - all three clusters started, and their system pods stayed in
    `ContainerCreating` with `failed to pull image "rancher/mirrored-pause:…"`;
  - importing one 163 MB tarball (the system images for both k3s releases
    plus `busybox:stable`) with `ctr -n k8s.io images import` took 2–3
    seconds per node, and every system pod was `Running` or `Completed`
    within 30 seconds, without deleting any pod;
  - a `busybox:stable` pod with `imagePullPolicy: IfNotPresent` ran and
    reached its emulator over HTTP: Floci by container name, floci-az and
    floci-gcp by IP, as their pods can't resolve container names;
  - from that pod, `https://1.1.1.1/` and `https://registry-1.docker.io/v2/`
    failed, and a pod using `nginx:1.27-alpine`, which wasn't preloaded,
    stayed in `ImagePullBackOff`; `crictl pull` from the node failed too.

  Not yet checked on a GitHub-hosted runner, where the rule needs `sudo`
  and the runner's iptables rather than Docker Desktop's VM. PR 3 does
  that before the Floci leg relies on it.

## Upstream components and both engines (2026-12-14)

- **Stale provider caps.** `account`, `organization`,
  `organizational-unit` and `vpc-flow-logs-bucket` declare AWS provider
  `< 6.0.0` at their latest releases. With the constraint overridden to
  `~> 6.75` in the root override file, all seven vendored components ran
  `init` on `hashicorp/aws` 6.75.0 under Terraform 1.14.9 and OpenTofu
  1.12.3.
- **OpenTofu file loading.** OpenTofu 1.12.3 and 1.13.9 ignored
  `required_version` in `.tf` files and enforced it only from `.tofu`
  files; with `x.tf` and `x.tofu` both present, OpenTofu loaded only
  `x.tofu`, and Terraform ignored `.tofu` files. A layout with providers
  once in `versions.tf` and the OpenTofu pin alone in `opentofu.tofu`
  initialized on both engines.
- **Tests.** One `.tftest.hcl` file using `mock_provider` passed unchanged
  under both engines.

## Serverless modes on the emulators (2026-12-15)

Floci stored EKS Auto Mode's `computeConfig` and Fargate profiles as
metadata, floci-az returned the AKS `sku` as sent, and floci-gcp
round-tripped `autopilot.enabled`. Each still ran a plain k3s cluster, so
none of the platforms' admission restrictions applied.

## azapi on floci-az (2026-12-15)

Terraform 1.14.9 and OpenTofu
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

## State backends on the emulators (2026-12-15)

Terraform 1.14.9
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

## Network policy on the emulators (2026-12-15)

None of Floci, floci-az or floci-gcp starts k3s (1.37) with
`--disable-network-policy`, and on all three a default-deny policy blocked
pod-to-pod traffic, by Service name and by pod IP. Adding an allow policy
for one labelled client (to the server, plus DNS) let that client through
and kept a second client blocked.

## Ratify with Gatekeeper on Floci (2026-12-15)

One EKS cluster on Floci (k3s v1.36.0+k3s1), with Gatekeeper 3.24.0 (chart
`validatingWebhookFailurePolicy=Fail`, external data on) and Ratify 1.4.9
(chart 1.15.10, cosign verifier with one public key, transparency-log check
off, Notation off, plain HTTP to the registry). A `registry:2` container on
the cluster's Docker network held three images, pushed from the host;
cosign v2.6.6 signed one with the trusted key and one with a second key,
with no transparency-log upload. Ratify's `RatifyVerification` template
(from the v1.4.9 tag) and gatekeeper-library's `K8sImageDigests` were
applied as `deny` constraints on one namespace, and each case created a
real pod there.

| Case | Ratify mutation on | Ratify mutation off |
|---|---|---|
| signed image, by digest | admitted | admitted |
| unsigned image, by digest | denied: `failed to verify the artifact` | denied: same |
| image signed by an untrusted key, by digest | denied: same | not rerun |
| signed image, tag only | **admitted**: the pod's image was rewritten to the verified digest | denied by `K8sImageDigests`: `uses an image without a digest` |
| any image with Ratify scaled to 0 | denied by the mutating webhook (`failed to send external data request`) | denied by the constraint: `System error calling external data provider` |
| pod in a namespace with no constraint, Ratify scaled to 0 | **denied** by the mutating webhook | admitted |

- Ratify's chart creates Gatekeeper `Assign` mutators for Pods, workloads
  and CronJobs, matching every namespace except `gatekeeper-system`,
  `kube-system` and `dapr-system`, with `failurePolicy: Fail`.
- With mutation off and `replicaCount=2`, without the experimental
  high-availability flag, verification gave the same results.
- Notation was not tested.
- Images: `floci/floci@sha256:a1e100040c39…`, `registry@sha256:a3d8aaa63ed8…`,
  `gcr.io/projectsigstore/cosign@sha256:c0a27beac000…`.

## Legacy components from AWS provider 5.x to 6.75 (2026-12-17)

- **Run.** `floci/floci:2.7.0` (pinned by digest in
  `ci/emulators.compose.yaml`), stack `core-use1-sandbox`, Terraform 1.17.3
  and OpenTofu 1.13.11. For each engine, each leaf legacy component was
  vendored, its root override file set to AWS `~> 5.0`, applied on Floci
  (resolving `hashicorp/aws` 5.100.0), then given the catalog's `~> 6.75`
  override, re-initialized with `-upgrade` (6.75.0) and planned against the
  state the 5.x apply left.
- **Result.** `tfstate-backend` v2.1.1, `vpc` v2.3.0 and
  `vpc-flow-logs-bucket` v1.537.0 each planned "No changes" on 6.75.0, on
  both engines. No release-note steps are needed for these three.
- **Run conditions.** The Floci provider swap removes Cloud Posse's
  `providers.tf`, which also declares `account_map_enabled` and
  `account_map`; the run declared them in a shim and set
  `account_map_enabled = false`. `tfstate-backend` reads the caller identity
  through `cloudposse/awsutils`, which was pointed at Floci's STS. `vpc` ran
  with `vpc_flow_logs_enabled = false`, because its flow-log module reads
  Atmos remote state through `cloudposse/utils`, which failed offline
  ("invalid current version"); the bucket it would write to is the
  `vpc-flow-logs-bucket` component, checked on its own. `vpc` also needed
  `subnet_type_tag_key`, which the sandbox stack doesn't set.
- **Not covered.** `organization`, `organizational-unit`, `account` and
  `account-map` need AWS Organizations, which Floci doesn't emulate; they
  have been initialized and validated on 6.75.0 on both engines, not
  applied and planned.

## Emulators run by Atmos (2026-12-17)

- **Run.** Floci as an Atmos emulator component (driver `floci/aws`, image
  `floci/floci:2.7.0` pinned by digest, port `127.0.0.1:4566`, the Docker
  socket mounted, `ephemeral: true`), started with `atmos emulator up aws
  -s core-use1-sandbox`, then `make floci-plan` for `vpc-flow-logs-bucket`
  and `atmos emulator down`.
- **Result.** On Atmos 1.235.0 and 1.235.1, `up` returned once the
  container was healthy (about 4 seconds), the plan showed 11 to add on
  Terraform 1.17.3 and OpenTofu 1.13.11, and `down` left no container.
- **Floor.** `atmos emulator` first shipped in 1.222.0. Releases 1.222.0
  through 1.234.1 rejected the `IP:port` host binding ("cannot parse
  'ports[0].host' as int"); 1.235.0 accepted it. Binding to every interface
  would allow an older floor, but would expose an emulator holding the
  Docker socket to the local network.
- **Health check.** Atmos turns a `CMD` list into one shell command joined
  by spaces, which lost the quoting of a `bash -c` script ("Bad file
  descriptor"); the same script as a single `CMD-SHELL` string passed.
- **Older installed Atmos.** Atmos 1.234.1 stopped on the `>= 1.235.0`
  constraint instead of switching to `version.use`.

## Atmos-native tooling (2026-12-17)

All on Atmos 1.235.1 with Terraform 1.17.3 and OpenTofu 1.13.11, no AWS
account or credentials.

- **Plans in the Floci stack** (`ci-use1-floci`, no files copied by hand):
  `vpc-flow-logs-bucket` 11 to add, `tfstate-backend` 9, `vpc` 36, the same
  on both engines. The caller identity read back as `000000000000`, Floci's
  account, through the stack's `floci` identity.
- **awsutils reached real AWS.** Before the Floci stack generated an
  `awsutils` provider with STS and IAM endpoints, `tfstate-backend`'s plan
  sent the test credentials to the real STS endpoint and got a 403: the
  awsutils provider ignores `AWS_ENDPOINT_URL`. The generated block points
  it at `127.0.0.1:4566`.
- **Mixins skipped.** A local-file `mixins:` entry in `component.yaml` was
  skipped without a message on `atmos vendor pull`: Atmos checks whether the
  mixin's source exists ("already materialized") instead of its destination.
  A relative path without `../` failed with "relative paths require a module
  with a pwd". So the version policy is a `generate:` section, not a mixin.
- **`required_providers` not inherited.** Atmos's `required_version` and
  `required_providers` keys took effect only in a component's own section,
  not from an abstract component it inherits or the stack-level
  `terraform:` section; `generate:` sections were inherited from both.
  `generate` wrote nothing on `plan` until
  `components.terraform.auto_generate_files: true`.
- **Identity needed everywhere.** Declaring the `floci` identity made every
  other stack fail with "no default identity configured". A global default
  identity of `kind: ambient` fixed it without changing their credentials,
  and the Floci stack's own default still won there.
- **Vendor lock.** After a generated `providers.tf` replaced upstream's,
  `atmos vendor verify` reported a checksum mismatch, and `atmos vendor pull`
  restored upstream's file from `vendor.lock.yaml`.
- **Job summaries.** In a simulated GitHub Actions run (`GITHUB_ACTIONS=true`,
  `GITHUB_STEP_SUMMARY` set), `atmos terraform plan`, `test` and `lint`
  wrote their own summaries; `atmos validate stacks`, `atmos ci validate`
  and `atmos vendor verify` wrote none, so the `atmos catalog` commands
  write a results table through the `ci` module's `ci.summary`. Nested
  `ci.group` calls inside a command step produced no log groups (GitHub
  groups don't nest), so checks print a header instead.
- **Identity placement on the floor.** Atmos 1.235.0 rejected the Floci
  stack's default identity under `terraform: auth:` ("additionalProperties
  'auth' not allowed"), which 1.235.1 accepts. A stack-level `auth:` section
  validated on both, and the Floci plan read Floci's account on both.
- **No Docker socket.** With the `/var/run/docker.sock` bind mount removed
  from the emulator, `atmos emulator up` still reported healthy and the
  three Floci plans (11, 9 and 36 to add) were unchanged: none of them needs
  a container started by the emulator.
