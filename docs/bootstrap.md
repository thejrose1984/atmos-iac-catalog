# Bootstrapping remote state (cold start)

Remote state is the foundation every other component depends on. Setting it up
has **two halves**:

1. **Create the backend** — provision the S3 bucket + DynamoDB lock table with
   the `tfstate-backend` component.
2. **Point Atmos at it** — configure the S3 backend in `atmos.yaml` so every
   component stores state there.

The catch is a chicken-and-egg: the component that *creates* the state backend
can't store its own state there until it exists. So the backend is created with
**local state**, then its state is **migrated into itself**.

## Prerequisites

- AWS credentials with admin rights (Cloud Posse calls this `SuperAdmin`).
- `atmos` (the `terraform` pin in [`../.tool-versions`](../.tool-versions) is auto-installed on first run).
- The component vendored locally: `atmos catalog vendor tfstate-backend`.

## Step 1 — Create the backend with local state

With `auto_generate_backend_file: false` in `atmos.yaml` (the default here), the
component uses local state on first apply:

```bash
atmos terraform apply tfstate-backend -s <stack>
```

This creates the encrypted, versioned S3 bucket and the DynamoDB lock table.
Keep `access_roles_enabled: false` for now — the IAM role ARNs it would grant
access to don't exist yet at cold start.

## Step 2 — Migrate state into the backend

Enable the S3 backend in `atmos.yaml` (uncomment and fill in the `backend` block
under `components.terraform`, using the bucket/table just created), then
re-initialize with state migration:

```bash
atmos terraform init tfstate-backend -s <stack> -- -migrate-state
```

Terraform copies the local state into the S3 bucket. From here on, every
component — including this one — uses remote state.

## Step 3 (org scale only) — enable access roles

After you've provisioned `account` / `account-map` / team roles, re-apply with
`access_roles_enabled: true` to grant the configured cross-account access:

```bash
atmos terraform apply tfstate-backend -s <stack>
```

Single-account projects can skip this and leave `access_roles_enabled: false`.

## Reference

Cloud Posse's [tfstate-backend component](https://docs.cloudposse.com/components/library/aws/tfstate-backend/)
and [Initializing the Terraform State S3 Backend](https://docs.cloudposse.com/layers/accounts/initialize-tfstate/).
