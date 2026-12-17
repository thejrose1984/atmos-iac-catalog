# SOC2 network baseline — VPC component

This catalog's VPC is based on the Cloud Posse [`aws-vpc`](https://github.com/cloudposse-terraform-components/aws-vpc)
component (`//src` @ `v2.3.0`), paired with [`aws-vpc-flow-logs-bucket`](https://github.com/cloudposse-terraform-components/aws-vpc-flow-logs-bucket)
(`//src` @ `v1.537.0`). Both are JIT-vendored — no Terraform is committed here.

## Control mapping

| SOC2 / CIS control | How it's satisfied | Where |
|---|---|---|
| CC6.1 / CC6.6 — network isolation | Private subnets across AZs; egress only via NAT gateways | `catalog/vpc` (`nat_gateway_enabled: true`) |
| CC6.6 — layered controls | Subnet NACLs + security groups (defense in depth) | `aws-vpc` component |
| CC7.1 / CC7.2 — monitoring | VPC Flow Logs enabled, capturing **ALL** traffic | `catalog/vpc` (`vpc_flow_logs_enabled`, `..._traffic_type: ALL`) |
| CC6.1 — encryption at rest | Flow-log S3 bucket SSE + versioning + public-access block | `aws-vpc-flow-logs-bucket` (module defaults) |
| Log retention | Flow logs retained ~365 days | `catalog/vpc-flow-logs-bucket` (`expiration_days: 365`) |

## Known gaps to close before an audit

1. **Default security group is not locked to deny-all (CIS AWS 5.4).** The VPC
   component does not manage the VPC's default security group. Close this with
   one of: an AWS Config managed rule `vpc-default-security-group-closed` with
   auto-remediation, an SCP, or a small dedicated component managing
   `aws_default_security_group` with no rules. Tracked as a follow-up.
2. **Reference-architecture prerequisites.** The Cloud Posse components assume:
   - an S3/DynamoDB **remote-state backend**, and
   - the **`account-map`** component (provider assume-role + the flow-logs
     bucket remote-state lookup).
   Deploy these before the VPC. Choosing these components was a deliberate
   trade-off: best-in-class SOC2 features in exchange for adopting the reference
   architecture.
3. **Flow-log KMS vs SSE-S3.** Confirm whether your auditor requires a
   customer-managed KMS key for the bucket; if so, set the bucket component's
   KMS inputs rather than relying on SSE-S3 defaults.

## Vendoring & version governance

These AWS components are JIT-vendored via `atmos vendor pull` (pinned in each
`components/terraform/<name>/component.yaml`), and Atmos writes the catalog
version policy in on every terraform command — see [`versions.md`](versions.md).
Pull and check with:

```bash
atmos catalog vendor   # atmos vendor pull + verify against vendor.lock.yaml
atmos catalog lint     # version policy (docs/versions.md)
```

The vendored `.tf` is git-ignored; only the `component.yaml` manifests are
committed.
