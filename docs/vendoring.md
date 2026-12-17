# Vendoring model: JIT-first

This catalog is built around **just-in-time (JIT) vendoring**. Terraform/OpenTofu
component code is **never committed here** — it is fetched on demand, at
`plan`/`apply` time (or in CI), from canonical upstream sources. What this repo
actually ships is *curated configuration*: stack-catalog manifests that declare,
per component, **where** the code comes from (`source`) and the **default
variables** to apply.

Two JIT mechanisms exist, in order of preference:

1. **Inline `source` provisioner** (preferred) — declare `source` on the
   component in its stack config; Atmos auto-vendors on first use.
2. **`atmos vendor pull`** — explicit pull driven by a `vendor.yaml` /
   `component.yaml` manifest. Use when a workflow needs the files materialized
   into `components/terraform/` ahead of time.

> The inline `source` provisioner is a relatively new Atmos feature. Confirm the
> exact schema, template-variable casing, and materialization path against your
> installed Atmos version with `atmos terraform source describe`.

> **Version-governed AWS components use mechanism 2 deliberately.** To pin the
> AWS provider and the engines we overlay constraint files
> (`overlays/catalog-versions.tf` and `overlays/opentofu.tofu`) onto each
> component, which needs a deterministic
> vendored directory. So AWS components ship a `component.yaml` and are pulled
> with `make vendor`. This is still JIT (git-ignored, pulled in the pipeline).
> See [`versions.md`](versions.md).

### A note on `overlays/` — it's a local convention, not an Atmos feature

`overlays/` holds HCL files we copy into each vendored component. **There is no
Atmos feature called "overlays."** The copy is plain shell — `make vendor` runs
`atmos vendor pull` and then `cp overlays/<file> components/terraform/<c>/` — so
Atmos is unaware of the directory; it works because it's just file copying.

Atmos *does* natively support the same capability, under the name
[**`mixins`**](https://atmos.tools/vendor/component-manifest/mixins/): a
`spec.mixins` list in `component.yaml` downloads files and overlays them onto the
vendored component (later entries override same-named files; each takes `uri`,
optional `version`, `filename`).

- **`catalog-versions.tf` is `mixins:`-migratable.** It only *adds* a file, which
  is exactly what a mixin does. Once this catalog is tagged, the `cp` can become
  the native `mixins:` entry already sketched in
  [`components/terraform/vpc/component.yaml`](../components/terraform/vpc/component.yaml)
  (remote Git `uri` — fully supported; local/relative `uri` paths need Atmos
  ≥ v1.4.27).
- **`floci-provider.tf` is *not* `mixins:`-migratable.** `make floci-plan` must
  first **delete** the Cloud Posse `provider.tf`, and `mixins` can only add or
  override files, never delete one. So the Floci provider swap stays a Makefile
  (`cp` + `rm`) step by necessity. See [`floci-local.md`](floci-local.md).

---

## 1. Declare a component via inline `source` (preferred)

Put the `source` block alongside the defaults in
`stacks/catalog/<name>/defaults.yaml`:

```yaml
# stacks/catalog/vpc/defaults.yaml
components:
  terraform:
    vpc:
      metadata:
        component: vpc
      source:
        # go-getter URI: `//` separates repo from subdir; pin with the version.
        uri: "github.com/cloudposse/terraform-aws-components//modules/vpc?ref={{ .version }}"
        version: "1.450.0"
        included_paths:
          - "**/*.tf"
        excluded_paths:
          - "**/*.md"
          - "test/**"
      vars:
        ipv4_primary_cidr_block: "10.0.0.0/16"
```

Atmos provisions the source automatically on the next `plan`/`apply`. It is
fetched into an isolated working directory (e.g. `.workdir/...`), which is
**git-ignored** — nothing lands in version control.

Drive it manually with the source subcommands:

```bash
atmos terraform source list                 # components that declare a source
atmos terraform source describe vpc -s <stack>   # resolved uri/version/paths
atmos terraform source pull vpc -s <stack>       # vendor now (--force to refresh)
atmos terraform plan vpc -s <stack>              # auto-vendors, then plans
```

## 2. Explicit pull with `atmos vendor pull` (fallback)

When you need the code materialized up front, declare it in a `vendor.yaml` at
the repo root (or a `component.yaml` inside the component folder):

```yaml
apiVersion: atmos/v1
kind: AtmosVendorConfig
metadata:
  name: atmos-iac-catalog
spec:
  sources:
    - component: "vpc"
      source: "github.com/cloudposse/terraform-aws-components//modules/vpc?ref={{ .Version }}"
      version: "1.450.0"
      targets:
        - "components/terraform/vpc"
      included_paths:
        - "**/*.tf"
```

```bash
atmos vendor pull            # everything in vendor.yaml
atmos vendor pull -c vpc     # just one component
```

Files land in `components/terraform/vpc/` and are **git-ignored** (see
`.gitignore`) so the JIT model holds: the manifest is the source of truth, not
the vendored code.

> Note the template-variable casing differs between the two features as
> documented upstream: inline `source` uses `{{ .version }}`, the `vendor.yaml`
> manifest uses `{{ .Version }}`. Verify with `describe` before relying on it.

---

## 3. How downstream projects consume this catalog

Because the catalog is curated *config*, consumers vendor the **stack-catalog
YAML** (not code) and let JIT pull the upstream terraform at their own
`plan`/`apply`. See [`../examples/consumer/vendor.yaml`](../examples/consumer/vendor.yaml):

```yaml
apiVersion: atmos/v1
kind: AtmosVendorConfig
spec:
  sources:
    - component: "vpc"
      source: "github.com/thejrose1984/atmos-iac-catalog.git//stacks/catalog/vpc?ref={{ .Version }}"
      version: "v0.4.0"       # a tag of THIS catalog (pin to the latest)
      targets:
        - "stacks/catalog/vpc"
      included_paths:
        - "**/*.yaml"
```

The consumer then imports the curated defaults and overrides per environment:

```yaml
# stacks/deploy/dev.yaml (in the consuming repo)
import:
  - catalog/vpc/defaults
components:
  terraform:
    vpc:
      vars:
        ipv4_primary_cidr_block: "10.10.0.0/16"
```

On `atmos terraform plan vpc -s <stack>` the consumer's Atmos reads the inherited
`source` and JIT-vendors the upstream module — no terraform code is committed on
either side.

## 4. Upgrading

Bump `version` in the relevant `source` block (or `vendor.yaml`) to a newer
upstream tag, then re-pull (`atmos terraform source pull ... --force`) or just
re-plan. Review the plan diff as you would any dependency upgrade.

## 5. Choosing the engine

Components stay engine-agnostic; the consuming project picks OpenTofu or
Terraform in its own `atmos.yaml`:

```yaml
components:
  terraform:
    command: tofu   # or "terraform"
```
