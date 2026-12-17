# Sandbox quickstart — single-account, start here

This is the fastest way to get **real infrastructure** out of this catalog
without starting from zero. It deploys into **one AWS account** with **no AWS
Organization, no account-map, and no cross-account role assumption** — just your
own credentials. It works for a sandbox, a personal account, or a lean
single-account production setup, and it graduates cleanly to the multi-account
[org tier](../stacks/deploy/foundation.yaml) later.

If you have no AWS account at all, you can still exercise the leaf components
locally against the Floci emulator — see [`floci-local.md`](floci-local.md).

## What you get

| Step | Component | What it is |
|---|---|---|
| 1 | `tfstate-backend` | Encrypted, versioned S3 bucket + DynamoDB lock table for Terraform state |
| 2 | `vpc-flow-logs-bucket` | Encrypted, versioned S3 bucket that stores VPC Flow Logs |
| 3 | `vpc` | A VPC with private subnets, NAT egress, and flow logs enabled |

Stop after Step 1 if all you need is managed remote state.

## How it differs from the org tier

The Cloud Posse components ship a `providers.tf` that **assumes a role** derived
from the multi-account `account-map` component. A single account has no such role
to assume. So in the sandbox stack the components inherit
`single-account-provider`
([`stacks/catalog/providers/single-account.yaml`](../stacks/catalog/providers/single-account.yaml)),
and Atmos replaces that file, before every command, with a plain provider that
uses your ambient AWS credentials directly. The Floci stack uses the same
provider.

> **Trade-off:** you give up the multi-account guardrails (cross-account roles,
> account-map) for a zero-Organization on-ramp. When you need them, graduate to
> [`stacks/deploy/foundation.yaml`](../stacks/deploy/foundation.yaml) and the
> [bootstrap procedure](bootstrap.md). The catalog config you wrote carries over;
> only the provider wiring changes.

## Prerequisites

- An AWS account and credentials with admin rights, exported the standard way
  (`AWS_PROFILE`, `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`, or SSO).
- `atmos` >= 1.235.0 (the pinned `terraform` engine from
  [`../.tool-versions`](../.tool-versions) is auto-installed on first run).
- Set your region: `export AWS_REGION=us-east-1` (or match the stack's `region`).

The deploy stack is [`stacks/deploy/sandbox.yaml`](../stacks/deploy/sandbox.yaml),
which resolves to the stack **`plat-use1-sandbox`** via the
`{tenant}-{environment}-{stage}` name pattern.

## Step 1 — Create the state backend (local state, then migrate)

Remote state is a chicken-and-egg: the backend can't store its own state until
it exists. So apply it first with **local** state, then migrate it into itself.

```bash
atmos catalog vendor tfstate-backend
atmos terraform plan  tfstate-backend -s plat-use1-sandbox   # review
atmos terraform apply tfstate-backend -s plat-use1-sandbox
```

Then enable the S3 backend in [`atmos.yaml`](../atmos.yaml) (set
`auto_generate_backend_file: true` and fill in the `backend.s3` block with the
bucket/table just created) and migrate:

```bash
atmos terraform init tfstate-backend -s plat-use1-sandbox -- -migrate-state
```

From here every component — including this one — uses remote state. Full detail:
[`bootstrap.md`](bootstrap.md). **A lean project can stop here.**

## Step 2 — Flow-logs bucket

```bash
atmos catalog vendor vpc-flow-logs-bucket
atmos terraform plan  vpc-flow-logs-bucket -s plat-use1-sandbox
atmos terraform apply vpc-flow-logs-bucket -s plat-use1-sandbox
```

A leaf component (no inbound remote state), so it applies immediately once the
backend exists.

## Step 3 — VPC

Apply **last**: the VPC reads the flow-logs bucket via `terraform_remote_state`,
so it needs the S3 backend enabled (Step 1 migrated) and Step 2 applied.

```bash
atmos catalog vendor vpc
atmos terraform plan  vpc -s plat-use1-sandbox
atmos terraform apply vpc -s plat-use1-sandbox
```

Network sizing (CIDR, AZs) lives in
[`stacks/deploy/sandbox.yaml`](../stacks/deploy/sandbox.yaml) — adjust there.

## What Atmos writes into the component

The catalog never applies on your behalf; you run the `plan` and `apply`.
Before each command Atmos writes the version policy's override files and the
single-account `providers.tf` into the vendored component (`atmos describe
component vpc -s plat-use1-sandbox` lists them under `generate`). Credentials
are whatever your shell already has: the stack's identity is `ambient`, which
leaves the environment alone.

## Graduating to multi-account

When you outgrow a single account, move to the org tier:
`tfstate-backend → organization → organizational-unit → account → account-map`,
in the org-tier stacks, whose components don't inherit
`single-account-provider`, so upstream's `providers.tf` assume-role chain takes
over (run `atmos catalog vendor` first to restore it). See [`bootstrap.md`](bootstrap.md) and the
[Foundational layer](../README.md#foundational-layer-start-here).
