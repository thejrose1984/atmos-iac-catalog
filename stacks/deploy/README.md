# Deployable stacks

Top-level stacks that compose `catalog/*` imports into concrete
tenant/environment/stage configurations (per `name_pattern` in `atmos.yaml`).
`atmos validate stacks` and CI operate on whatever lives here.

| Stack file | Resolves to | Composes |
|---|---|---|
| [`foundation.yaml`](foundation.yaml) | `core-gbl-root` | Tier 0 `tfstate-backend` + Tier 1 `organization` — the foundation the catalog promotes |
| [`example.yaml`](example.yaml) | `core-use1-sandbox` | Tier 3 `vpc` + `vpc-flow-logs-bucket` — shelved workload reference |

Both are **NON-PRODUCTION reference fixtures** — this is a source catalog, not a
live deployment. They exist so the foundational *and* workload paths are both
validated in CI, and as copy-paste starting points for a consuming repo. See
[`../../docs/bootstrap.md`](../../docs/bootstrap.md) for the cold-start procedure.
