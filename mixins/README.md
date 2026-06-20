# mixins/

Reserved for **YAML Atmos mixins** — reusable stack-configuration fragments
imported into stacks via `import:` (see https://atmos.tools/core-concepts/stacks/mixins).

This is intentionally distinct from [`overlays/`](../overlays/), which holds
**HCL file overlays** copied into JIT-vendored component directories at vendor
time (e.g. the version policy and the Floci local-dev provider). Those are
Terraform files, not stack config, so they cannot live here.
