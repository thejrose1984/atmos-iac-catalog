# stacks/mixins/

Reserved for **YAML Atmos mixins** — reusable stack-configuration fragments
imported into stacks via `import:` (see https://atmos.tools/core-concepts/stacks/mixins).

| Mixin | What it does |
|---|---|
| [`policy.yaml`](policy.yaml) | runs the catalog's stack policy before every plan and apply; every deploy stack needs it |
| [`compliance/soc2.yaml`](compliance/soc2.yaml) | turns on the SOC 2 profile, and imports `policy` |
| [`compliance/cis-level1.yaml`](compliance/cis-level1.yaml) | turns on the optional CIS Level 1 profile, and imports `policy`; works alongside `soc2` |

See [`docs/policy-and-tenancy.md`](../../docs/policy-and-tenancy.md#running-the-policy).

It sits under `stacks/` because stack imports resolve from there (ADR 0001,
D3). A later PR adds `availability/` (D12). It is not a top-level stack path: `atmos.yaml` includes only
`deploy/**`.
