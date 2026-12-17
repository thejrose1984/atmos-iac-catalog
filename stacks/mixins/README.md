# stacks/mixins/

Reserved for **YAML Atmos mixins** — reusable stack-configuration fragments
imported into stacks via `import:` (see https://atmos.tools/core-concepts/stacks/mixins).

Not for the HCL Atmos writes into vendored components (the version policy and
the single-account provider): those are abstract components that a
component inherits, in
[`stacks/catalog/versions/`](../catalog/versions/) and
[`stacks/catalog/providers/`](../catalog/providers/). Atmos's `mixins:` key in
`component.yaml` (files pulled at vendor time) isn't used: Atmos 1.235.1
silently skips local-file mixins, and generated files keep the policy in the
stack, where `atmos describe component` shows it.

| Mixin | What it does |
|---|---|
| [`policy.yaml`](policy.yaml) | runs the catalog's stack policy before every plan and apply; every deploy stack needs it |
| [`compliance/soc2.yaml`](compliance/soc2.yaml) | turns on the SOC 2 profile, and imports `policy` |
| [`compliance/cis-level1.yaml`](compliance/cis-level1.yaml) | turns on the optional CIS Level 1 profile, and imports `policy`; works alongside `soc2` |

See [`docs/policy-and-tenancy.md`](../../docs/policy-and-tenancy.md#running-the-policy).

It sits under `stacks/` because stack imports resolve from there (ADR 0001,
D3). A later PR adds `availability/` (D12). It is not a top-level stack path: `atmos.yaml` includes only
`deploy/**`.
