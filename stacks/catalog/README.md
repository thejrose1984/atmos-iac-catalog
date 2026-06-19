# Stack catalog (the curated config — source of truth)

This is where the catalog's real content lives. Each component gets a folder
mirroring `components/terraform/<name>/`, e.g. `stacks/catalog/vpc/defaults.yaml`.

Under [JIT vendoring](../../docs/vendoring.md) each `defaults.yaml` carries:

1. an inline **`source`** block — *where* the upstream terraform comes from and
   the pinned **`version`**; Atmos vendors it just-in-time, and
2. curated default **`vars`** — sane defaults consumers inherit.

```yaml
# stacks/catalog/vpc/defaults.yaml
components:
  terraform:
    vpc:
      metadata:
        component: vpc
      source:
        uri: "github.com/cloudposse/terraform-aws-components//modules/vpc?ref={{ .version }}"
        version: "1.450.0"
        included_paths: ["**/*.tf"]
      vars:
        ipv4_primary_cidr_block: "10.0.0.0/16"
```

Downstream stacks import these to stay DRY:

```yaml
import:
  - catalog/vpc/defaults
```

These manifests are imported, never deployed directly, so they are excluded from
top-level stack processing in `atmos.yaml`. No catalog entries exist yet.
