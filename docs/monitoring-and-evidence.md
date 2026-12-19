# Monitoring and compliance evidence

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decision D15. The ADR records the decisions: managed Prometheus with a baseline
of alerts, threat detection and image scanning named by SOC 2 stacks, audit logs
exported outside the cluster's account, and evidence kept in write-once storage
for the audit period. This note records how the components meet them, with the
per-cloud facts they rest on. It can change as the components are built, but a
change that contradicts those decisions needs a new ADR.

## Managed Prometheus

Amazon, Microsoft and Google documentation, checked 2026-12-15:

- **EKS:** Amazon Managed Service for Prometheus with its agentless managed
  scraper, which needs the private endpoint the cluster already has (ADR
  D14) and gets access through an access entry. Alert rules are rule
  groups in the workspace, routed by its Alertmanager. A workspace with a
  customer-managed key can't use managed scrapers, so the metrics workspace
  uses an AWS-owned key.
- **AKS Automatic:** managed Prometheus and Container Insights, which
  Automatic turns on by default. Alert rules are Azure Monitor Prometheus
  rule groups, routed through an action group.
- **GKE Autopilot:** Managed Service for Prometheus, which Autopilot runs by
  default and can't turn off. Alert rules are `Rules` resources, alerting
  through Cloud Monitoring.

The key-deletion alert comes from the key service's audit events: an
EventBridge rule on AWS, a log alert on Key Vault's audit logs on Azure,
and a log-based alert on GCP.

For EKS, set `alert_destination` to a standard SNS topic ARN in the
cluster region. Enable a CloudTrail trail recording KMS write management
events and allow `events.amazonaws.com` to publish to the topic. If the topic
uses a customer-managed KMS key, its key policy must also allow
`events.amazonaws.com` to use `kms:Decrypt` and `kms:GenerateDataKey`.
Confirm its subscriptions and test delivery. The `<cluster>-kms` rule forwards
`ScheduleKeyDeletion` and `DisableKey` events for all keys in that account
and region, including keys created outside EKS. Clusters sharing a topic
can generate duplicate alerts. Cover other regions separately. Leaving
the destination empty omits the rule and target on stacks where policy
allows this.

## Threat detection and image scanning

- **Threat detection:** GuardDuty Runtime Monitoring (which supports EKS
  Auto Mode), Microsoft Defender for Containers, and Security Command
  Center's Container Threat Detection (Premium or Enterprise, Autopilot
  1.28 or later). Each is turned on for a whole account, subscription or
  organization, usually by a security team acting as delegated
  administrator. Whether the Defender sensor runs on AKS Automatic is a
  first-deployment check, since Microsoft's documentation covers AKS but
  not Automatic by name.
- **Image scanning:** Amazon Inspector for ECR, Defender for Containers for
  ACR, and Artifact Analysis for Artifact Registry. It is also CIS Level 1
  item 5.1 on all three benchmarks ([CIS note](cis-level1.md)).

## Application logs

Container logs can hold confidential data (C1). AKS Automatic sends them to
Container Insights, GKE to Cloud Logging, and EKS Auto Mode collects none
until a log agent is added.

## Audit-log export

- **AWS:** a CloudWatch Logs subscription filter to a destination in the
  adopter's log-archive account;
- **Azure:** a diagnostic setting sending `kube-audit` and
  `kube-audit-admin` to a Log Analytics workspace or storage account in
  another subscription;
- **GCP:** a log sink to a bucket in another project.

Retention in the cluster's own account stays as ADR D17 sets it.

## Compliance evidence

### Why the catalog keeps its own

Documentation checked 2026-12-15:

- Gatekeeper's audit results live only in each constraint's status. Its
  violation export (Dapr or a disk sidecar) and `--emit-audit-events` are
  alpha, the export can drop messages, and none of them can be set on AKS
  Automatic's managed Gatekeeper.
- Azure Policy doesn't document how long it keeps compliance history; its
  queries default to the last day.
- GitHub Actions keeps logs and artifacts 90 days by default, and at most
  90 days in a public repository.

### Sources

- **Admission denials:** Kubernetes audit events record each request's
  response status at every level, so a webhook denial and its message are
  in the control-plane audit logs. PR 6 confirms it on k3s with the API
  server's audit log turned on.
- **Audit violations:** the `k8s/evidence` CronJob reads every constraint's
  status, with read-only access to the constraint resources (Gatekeeper's
  on EKS and GKE, the Azure Policy add-on's on AKS), and writes one JSON
  file a day. It uses no alpha feature. Gatekeeper's metrics still drive
  the alerts; the snapshots are the record.
- **Deployment evidence:** `atmos catalog evidence` (a later PR) uploads the stack and plan
  rules' OPA results as JSON, the plan's hash, the commit SHA and the
  approver.

### Storage

Evidence is written once and never rewritten, so it can take a *locked*
retention, which Velero's bucket can't ([DR note](disaster-recovery.md)):

| | AWS | Azure | GCP |
|---|---|---|---|
| Lock | S3 Object Lock in compliance mode | a locked time-based immutability policy | a locked bucket retention policy |
| Out of region | replication to a bucket in the other region that also has Object Lock in compliance mode | geo-redundant storage | a dual-region bucket with the same locked retention |

A GCS retention policy applies to a whole bucket, which is why the evidence
can't share the backup bucket.

### CI

Floci refuses deletes under Object Lock in compliance mode and floci-gcp
refuses overwrites under a bucket retention policy
([evidence](adr/0001-evidence.md#immutability-with-velero-on-floci-2026-12-15),
[evidence](adr/0001-evidence.md#immutability-with-velero-on-floci-gcp-2026-12-15)),
so the snapshot job's test writes there and checks that a delete fails.
floci-az has no immutability policies
([floci-io/floci-az#988](https://github.com/floci-io/floci-az/issues/988)),
so the Azure leg tests only the plan rule, as an exception with an expiry.
