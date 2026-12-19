# Sandbox quickstart: one AWS account, start here

This deploys remote state and a private network into **one AWS account** with
your own credentials. With no AWS account, you can run the same components on
the Floci emulator instead: see [`floci-local.md`](floci-local.md).

| Step | Component | What it is |
|---|---|---|
| 1 | `aws/tfstate-backend` | Encrypted, versioned S3 bucket for Terraform state, with native locking |
| 2 | `aws/network` | A private VPC across three zones: node and endpoint subnets, a NAT gateway per zone, endpoints for AWS services, and flow logs in an encrypted bucket ([`networking.md`](networking.md)) |

Stop after step 1 if managed state is all you need. The cluster, `aws/eks`,
joins the sandbox once `k8s/eks-auto-mode` gives it nodes.

> [!NOTE]
> The network costs money while it exists, mainly for the three NAT gateways
> and the interface endpoints.

## Prerequisites

- An AWS account, and credentials in your shell for a role that can create
  S3 buckets, KMS keys and VPCs (`AWS_PROFILE`, SSO or similar). The stack's
  identity is `ambient`, so Atmos uses them as they are.
- `atmos` >= 1.235.0. It installs the pinned engine on first run.

## Step 0: make the stack yours

Copy [`stacks/deploy/sandbox.yaml`](../stacks/deploy/sandbox.yaml) and replace:

- `acme-…` in the bucket and resource names; bucket names are globally unique,
- the account ID `123456789012` in the key alias,
- `state_access_principals`: the role you deploy with. The bucket refuses
  everyone else, you included if you leave it out,
- `vpc_cidr`, if `10.20.0.0/16` overlaps another network you'll connect.

Its name is `plat-use1-sandbox`, from `{tenant}-{environment}-{stage}`.

## Step 1: the state backend

The bucket can't hold its own state until it exists, so it's applied with
local state first:

1. In your own repo's `atmos.yaml`, set
   `components.terraform.auto_generate_backend_file: true`, so Atmos writes the
   stack's s3 backend. Without it, state stays on your machine. The stack
   already has the rest of `bootstrap.md`'s step 1.
2. Follow steps 2 and 3 of [`bootstrap.md`](bootstrap.md) with
   `-s plat-use1-sandbox`.

In a clone of this repo, leave `atmos.yaml` alone: its test stack has no
backend. Instead, after step 2 of `bootstrap.md`, run
`export ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE=true`, and keep it
set for every later command, the network's included.

## Step 2: the network

```bash
atmos terraform plan  aws/network -s plat-use1-sandbox
atmos terraform apply aws/network -s plat-use1-sandbox
```

## More than one account

Deploy a stack per account, each with that account's credentials and its own
state backend. The catalog doesn't create accounts or manage AWS Organizations
([ADR 0002](adr/0002-retire-organization-tier.md)).

## Coming from the legacy components

`vpc` and `tfstate-backend`, up to `v0.5.0`, were vendored Cloud Posse
components. There's no in-place upgrade: pointing an existing deployment at
the new components would create a second network and bucket. Stay on the tag
you use, or build the new network beside the old one and move workloads over.
