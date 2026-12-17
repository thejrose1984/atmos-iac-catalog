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

It sits under `stacks/` because stack imports resolve from there (ADR 0001,
D3). Later PRs add `compliance/` (D13) and `availability/` (D12) here. It is
not a top-level stack path: `atmos.yaml` includes only `deploy/**`.
