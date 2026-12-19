# Deployable stacks

Top-level stacks that compose `catalog/*` imports into concrete
tenant/environment/stage configurations (per `name_pattern` in `atmos.yaml`).
`atmos validate stacks` and CI operate on whatever lives here. Every stack imports
`mixins/policy` (or a compliance mixin, which includes it); `atmos catalog policy`
fails one that doesn't.

| Stack file | Resolves to | Composes |
|---|---|---|
| [`sandbox.yaml`](sandbox.yaml) | `plat-use1-sandbox` | **Start here** — single-account on-ramp: `tfstate-backend` + `vpc-flow-logs-bucket` + `vpc`, no Organization/role assumption ([quickstart](../../docs/sandbox.md)) |

These are **NON-PRODUCTION reference fixtures** — this is a source catalog, not a
live deployment. They're validated in CI, and are copy-paste starting points for
a consuming repo: start with [`sandbox.yaml`](sandbox.yaml) and its
[quickstart](../../docs/sandbox.md). `aws/floci.yaml` and `test.yaml` are CI's
own stacks.
