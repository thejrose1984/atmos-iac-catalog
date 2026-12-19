# Local dev against Floci (local AWS emulator)

[Floci](https://floci.io) is an MIT-licensed local AWS emulator (LocalStack
alternative) that serves AWS-shaped APIs on `http://127.0.0.1:4566`. We use it
to take catalog components past the offline checks (`atmos validate stacks`,
`fmt`, version lint) and actually run `terraform init → plan`, without an AWS
account, credentials, or spend.

Everything is Atmos: the emulator, the credentials, the provider and the plan.
Nothing is copied into a component by hand.

## Prerequisites

- Docker.
- Atmos >= 1.235.0 (the floor). It installs the pinned engines and every
  other tool itself.

## Quick start

```bash
atmos catalog smoke                                   # up, bootstrap aws/tfstate-backend, apply aws/network and aws/eks, plan vpc-flow-logs-bucket, tfstate-backend, vpc, down
atmos catalog smoke --components vpc-flow-logs-bucket # just one
ATMOS_COMPONENTS_TERRAFORM_COMMAND=tofu atmos catalog smoke   # on OpenTofu

# Or step by step:
atmos emulator up aws -s ci-use1-floci                # starts Floci and waits until healthy
# Every component but aws/tfstate-backend keeps its state in that bucket on
# Floci, so bootstrap it first, as in docs/bootstrap.md. This repo's atmos.yaml
# writes no backend unless told to, so the later commands turn it on:
atmos terraform apply aws/tfstate-backend -s ci-use1-floci
export ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE=true
ATMOS_COMPONENTS_TERRAFORM_INIT_RUN_RECONFIGURE=false \
  atmos terraform init aws/tfstate-backend -s ci-use1-floci -- -migrate-state -force-copy
atmos catalog vendor vpc
atmos terraform plan vpc -s ci-use1-floci
atmos emulator down aws -s ci-use1-floci
```

## How it works

The Floci stack, [`stacks/deploy/aws/floci.yaml`](../stacks/deploy/aws/floci.yaml)
(`ci-use1-floci`), carries everything emulator-specific as stack
configuration:

1. **The emulator.** It imports
   [`stacks/catalog/emulator/aws.yaml`](../stacks/catalog/emulator/aws.yaml):
   the `aws` emulator component, driver `floci/aws`, image pinned by digest,
   port bound to 127.0.0.1. `atmos emulator up` starts it and waits for its
   `/_floci/init` readiness endpoint.
2. **The credentials.** The `floci` identity (`kind: aws/emulator` in
   `atmos.yaml`) is this stack's default. Every command in the stack gets
   Floci's endpoint and test credentials, and Atmos writes a
   `providers_override.tf.json` with them and the skip flags. No other stack
   can point at an emulator: the global default identity is `ambient`.
3. **The provider.** The vendored Cloud Posse components ship a `providers.tf`
   that **assumes a role derived from the `account-map` component's remote
   state**, a chain that needs real AWS Organizations and an S3 state backend.
   The components here inherit `single-account-provider`
   ([`stacks/catalog/providers/single-account.yaml`](../stacks/catalog/providers/single-account.yaml)),
   so Atmos overwrites that file with a plain provider before each command.
   `tfstate-backend` also gets a generated `awsutils` provider pointed at
   Floci: its STS and IAM calls would otherwise go to real AWS.
4. **The version policy.** As in every stack, the legacy components inherit
   `legacy-versions` (docs/versions.md).
5. `atmos terraform plan <component> -s ci-use1-floci`.

State is local: `auto_generate_backend_file` is `false` in
[`atmos.yaml`](../atmos.yaml), so no S3 backend is needed to `plan`. After a
plan here, `atmos catalog vendor` restores upstream's `providers.tf` (from
`vendor.lock.yaml`) before you use the component in an org-tier stack.

## Scope & limits

Floci does **not** emulate AWS Organizations or Account Management, so the
org/account-vending components cannot be planned against it:

| Component | Backing service | Floci-plannable |
|---|---|---|
| `aws/tfstate-backend` | S3, KMS | ✅ applied, then a second plan; Floci doesn't keep a key's rotation period ([floci#11510](https://github.com/floci-io/floci/issues/11510), an `emulator-gap` exception) |
| `aws/network` | EC2/VPC, S3, KMS | ✅ applied, then a second plan; the same key rotation gap. Runs in us-west-2, because one of Floci's three us-east-1 zones is one EKS can't use |
| `aws/eks` | EKS, IAM, KMS, CloudWatch Logs | ✅ applied, then a second plan; the same key rotation gap. Floci's EKS mock answers AWS's API with no Kubernetes behind it, so it needs no Docker socket |
| `vpc-flow-logs-bucket` | S3 | ✅ |
| `tfstate-backend` | S3 + DynamoDB | ✅ |
| `vpc` | EC2/VPC | ✅ with flow logs off in the Floci stack (they read the bucket through remote state) |
| `organization`, `organizational-unit`, `account`, `account-map` | AWS Organizations | ❌ unsupported by Floci |

## CI

`validate.yml`'s `test-engines` job runs `atmos catalog smoke` on every PR, on
both engines and on Atmos's `use` and floor. Each plan writes its summary
(resource badges, the diff, a reproduce command) to the job summary.

A **separate, opt-in** workflow,
[`.github/workflows/floci-smoke.yml`](../.github/workflows/floci-smoke.yml),
plans other components or another engine. It is **non-blocking** and runs only
when:

- **manually dispatched** (Actions → `floci-smoke` → Run workflow, with
  `components` and `engine` inputs), or
- a pull request is **labeled `floci-smoke`**.
