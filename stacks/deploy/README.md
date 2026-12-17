# Deployable stacks

Top-level stacks that compose `catalog/*` imports into concrete
tenant/environment/stage configurations (per `name_pattern` in `atmos.yaml`).
`atmos validate stacks` and CI operate on whatever lives here. Every stack imports
`mixins/policy` (or a compliance mixin, which includes it); `atmos catalog policy`
fails one that doesn't.

| Stack file | Resolves to | Composes |
|---|---|---|
| [`sandbox.yaml`](sandbox.yaml) | `plat-use1-sandbox` | **Start here** — single-account on-ramp: `tfstate-backend` + `vpc-flow-logs-bucket` + `vpc`, no Organization/role assumption ([quickstart](../../docs/sandbox.md)) |
| [`foundation.yaml`](foundation.yaml) | `core-gbl-root` | Tier 0 `tfstate-backend` + Tier 1 `organization` — the multi-account foundation the catalog promotes |
| [`example.yaml`](example.yaml) | `core-use1-sandbox` | Tier 3 `vpc` + `vpc-flow-logs-bucket` — org-coupled workload reference |

These are **NON-PRODUCTION reference fixtures** — this is a source catalog, not a
live deployment. They exist so the single-account, foundational, *and* workload
paths are all validated in CI, and as copy-paste starting points for a consuming
repo. New users should start with [`sandbox.yaml`](sandbox.yaml) and its
[quickstart](../../docs/sandbox.md); for the multi-account cold start see
[`../../docs/bootstrap.md`](../../docs/bootstrap.md).
