# Component: `example`

A trivial, **provider-free** component used to validate the catalog's scaffolding
and demonstrate the vendoring workflow. It creates a single built-in
`terraform_data` resource — no cloud provider, no credentials, no state backend
required — and works identically under OpenTofu and Terraform.

Use it as the template for real components: swap `terraform_data` for actual
resources, add the necessary `required_providers` to `versions.tf`, and keep the
`enabled` pattern.

## Usage (in a consuming project)

After vendoring this component, reference it from a stack manifest:

```yaml
import:
  - catalog/example/defaults

components:
  terraform:
    example:
      vars:
        name: my-instance
        tags:
          Team: platform
```

## Inputs

| Name      | Description                                            | Type          | Default | Required |
|-----------|--------------------------------------------------------|---------------|---------|:--------:|
| `name`    | A logical name for this example instance.              | `string`      | n/a     | yes      |
| `enabled` | When false, the component creates no resources.        | `bool`        | `true`  | no       |
| `tags`    | Key/value tags carried through to the example output.  | `map(string)` | `{}`    | no       |

## Outputs

| Name      | Description                                                       |
|-----------|------------------------------------------------------------------|
| `id`      | ID of the example resource, or `null` when the component is off.  |
| `name`    | The logical name passed into the component.                       |
| `enabled` | Whether the component created resources.                         |

## Requirements

- Terraform >= 1.4.0, or OpenTofu >= 1.6.0
