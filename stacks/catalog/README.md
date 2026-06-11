# Stack catalog (service catalog)

Reusable, importable stack manifests holding each component's default
configuration. **Mirror the component layout**: for `components/terraform/vpc/`,
create `stacks/catalog/vpc/defaults.yaml`. Downstream stacks import these to
stay DRY:

```yaml
import:
  - catalog/vpc/defaults
```

These manifests are imported, never deployed directly, so they are excluded from
top-level stack processing in `atmos.yaml`. No catalog entries exist yet — each
is added alongside its component.
