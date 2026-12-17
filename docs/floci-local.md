# Local dev against Floci (local AWS emulator)

[Floci](https://floci.io) is an MIT-licensed local AWS emulator (LocalStack
alternative) that serves AWS-shaped APIs on `http://localhost:4566`. We use it
to take catalog components past the offline checks (`atmos validate stacks`,
`fmt`, version lint) and actually run `terraform init → plan` — without an AWS
account, credentials, or spend.

> **Status: proof-of-concept.** Wired for one component
> (`vpc-flow-logs-bucket`) to validate the approach before broadening. See
> [Scope & limits](#scope--limits) before assuming a component will work.

## Prerequisites

- Docker, and Atmos >= 1.235.0: Floci is the stack's `aws` emulator component ([`stacks/catalog/emulator/aws.yaml`](../stacks/catalog/emulator/aws.yaml)), which `atmos emulator` runs with its image pinned by digest and its port bound to 127.0.0.1
- `atmos` (the pinned engine from `.tool-versions` is auto-installed on first run; `make tools` pre-warms it)

## Quick start

```bash
make floci-up                      # atmos emulator up aws -s $STACK (127.0.0.1:4566)
make floci-plan                    # vendor vpc-flow-logs-bucket + plan against Floci
make floci-plan COMPONENT=vpc STACK=core-use1-sandbox   # try another component
make floci-down                    # stop the emulator
```

`STACK` defaults to `core-use1-sandbox` — the stack resolved from
[`stacks/deploy/example.yaml`](../stacks/deploy/example.yaml) via the
`{tenant}-{environment}-{stage}` name pattern.

## How `floci-plan` works

The vendored Cloud Posse components ship a `provider.tf` that **assumes a role
derived from the `account-map` component's remote state** — a chain that needs
real AWS Organizations and an S3 state backend. Floci emulates neither, so the
target rewrites the JIT-vendored component before planning:

1. `atmos vendor pull -c <COMPONENT>` — pull the component's `.tf` (git-ignored).
2. Copy [`overlays/catalog-versions.tf`](../overlays/catalog-versions.tf) in (the normal version overlay).
3. **Delete `provider.tf`/`providers.tf`** and copy [`overlays/floci-provider.tf`](../overlays/floci-provider.tf) in — a plain `aws` provider with throwaway creds and no role assumption. The emulator endpoint comes from `AWS_ENDPOINT_URL=http://localhost:4566` (exported by the target), which the provider applies to every service.
4. `atmos terraform plan <COMPONENT> -s <STACK>`.

State is local: `auto_generate_backend_file` is `false` in
[`atmos.yaml`](../atmos.yaml), so no S3 backend is needed to `plan`.

## Scope & limits

Floci does **not** emulate AWS Organizations or Account Management, so the
org/account-vending components cannot be planned against it:

| Component | Backing service | Floci-plannable |
|---|---|---|
| `vpc-flow-logs-bucket` | S3 | ✅ (current target) |
| `tfstate-backend` | S3 + DynamoDB | ✅ likely |
| `vpc` | EC2/VPC | ⚠️ needs the remote-state read to `vpc-flow-logs-bucket` stubbed |
| `organization`, `organizational-unit`, `account`, `account-map` | AWS Organizations | ❌ unsupported by Floci |

### Expected first-run blocker

Removing `provider.tf` removes the inline `module "iam_roles"` block in the
leaf S3 components. If a component references `account-map` remote state
*elsewhere* (the `vpc` component reads the flow-logs bucket this way), `plan`
will fail on a `terraform_remote_state` data source. That is the next
integration step — stub or point those reads at a Floci-backed state bucket —
and is why `vpc-flow-logs-bucket` (no inbound remote state) is the first target.

## CI

A **separate, opt-in** workflow runs this plan in CI:
[`.github/workflows/floci-smoke.yml`](../.github/workflows/floci-smoke.yml). It
is deliberately not part of `validate.yml` (which stays fast and offline) and is
**non-blocking** — it runs only when:

- **manually dispatched** (Actions → `floci-smoke` → Run workflow, with optional
  `component` / `stack` inputs), or
- a pull request is **labeled `floci-smoke`**.

It runs the same steps as the `make floci-*` targets — start Floci, wait until
its `/_floci/init` readiness endpoint answers, then vendor + provider-swap +
`atmos terraform plan` — but **inlines them** rather than calling `make`, so the
smoke test stays self-contained and doesn't drift with local dev tooling.
Because it only triggers on dispatch or an explicit label, it never gates
ordinary merges while the emulated plan matures.
