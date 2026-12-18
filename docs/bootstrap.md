# Bootstrapping remote state (cold start)

Remote state is the foundation every other component depends on (ADR 0001,
D2). On AWS it's the catalog-owned `aws/tfstate-backend` component: an S3
bucket with S3 native locking (no DynamoDB table), encrypted with a
customer-managed KMS key, versioned, and usable only by the principals you
list.

The catch is a chicken-and-egg: the component that *creates* the bucket can't
keep its state there until the bucket exists. So it's created with **local
state**, then its state **moves into the bucket**. `atmos catalog smoke` runs
these same steps on Floci on every PR, on both engines.

An adopter that already has a backend, such as HCP Terraform or an existing
bucket, skips this and points its stacks' `backend_type` and `backend` at it.
The SOC 2 profile still requires it to be remote and, for S3, encrypted with
a customer-managed key.

## Prerequisites

- AWS credentials allowed to create S3 buckets, KMS keys and bucket policies.
- `atmos` (it installs the pinned `terraform` or `tofu` on first run).
- The ARNs of the deploy role and the break-glass role. The bucket policy
  refuses every other principal, so the identity running these steps must be
  one of them.

## Step 1: configure the stack

In your `atmos.yaml`, set `components.terraform.auto_generate_backend_file: true`,
so Atmos writes each stack's backend into its components. In the deploy stack, import the catalog entry, set the bucket's name and who
may use it, and set the s3 backend every component will use:

```yaml
import:
  - catalog/aws/tfstate-backend

terraform:
  backend_type: s3
  backend:
    s3:
      bucket: acme-prod-use1-tfstate # the same as name below
      key: terraform.tfstate
      region: us-east-1
      encrypt: true
      use_lockfile: true
      # The key's alias ARN: alias/<name> in this account and region. It's
      # known before the key exists, so a SOC 2 stack passes the stack policy
      # from the first plan; the bucket policy accepts it.
      kms_key_id: arn:aws:kms:us-east-1:123456789012:alias/acme-prod-use1-tfstate

components:
  terraform:
    aws/tfstate-backend:
      vars:
        name: acme-prod-use1-tfstate
        state_access_principals:
          - arn:aws:iam::123456789012:role/deploy
          - arn:aws:iam::123456789012:role/break-glass
```

> [!WARNING]
> Every stack that keeps state in this bucket must set `kms_key_id` to this
> alias ARN (or the key's ARN). The bucket policy refuses any other key. With
> `encrypt: true` and no `kms_key_id`, Terraform asks for S3-managed
> encryption (`AES256`), so every state write fails with `AccessDenied`.

## Step 2: create the backend with local state

The bucket doesn't exist yet, so tell Atmos not to write the backend file for
these two commands. Terraform then keeps the state locally:

```bash
export ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE=false
atmos terraform plan aws/tfstate-backend -s <stack>
atmos terraform apply aws/tfstate-backend -s <stack>
unset ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE
```

## Step 3: move its state into the bucket

Atmos now writes the s3 backend. `atmos.yaml` sets `init_run_reconfigure`,
which would start from empty state instead of moving it, so turn it off for
this one command:

```bash
ATMOS_COMPONENTS_TERRAFORM_INIT_RUN_RECONFIGURE=false \
  atmos terraform init aws/tfstate-backend -s <stack> -- -migrate-state -force-copy
atmos terraform plan aws/tfstate-backend -s <stack>   # must show no changes
```

Then delete the local copy, `components/terraform/aws/tfstate-backend/terraform.tfstate.d/`,
so nobody applies from it later. From here on, every component, this one
included, keeps its state in the bucket.

The bucket policy refuses a put that asks for S3-managed encryption, names
another KMS key, or asks for `aws:kms` without naming one (which would use the
AWS-managed `aws/s3` key). A put with no encryption header gets the bucket's
default, the state key.

## Destroying it

The bucket has `force_destroy = false` and the key a 30-day deletion window.
Destroy the backend last of all, once no component has state in it
([`disaster-recovery.md`](disaster-recovery.md)).

## Legacy `tfstate-backend`

The vendored Cloud Posse `tfstate-backend` (S3 and a DynamoDB lock table) is
legacy (ADR 0001, D2). Its bootstrap is the same, with its own names: apply it
with `ATMOS_COMPONENTS_TERRAFORM_AUTO_GENERATE_BACKEND_FILE=false` and
`access_roles_enabled: false`, set the stack's s3 backend to its bucket and
table, then run Step 3 against `tfstate-backend`. At organization scale,
re-apply it with `access_roles_enabled: true` once the account roles exist.
See Cloud Posse's
[tfstate-backend component](https://docs.cloudposse.com/components/library/aws/tfstate-backend/).
