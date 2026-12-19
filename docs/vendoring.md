# Using the catalog's components

Every component is committed code in this repo (ADR 0001, D2), and nothing is
vendored into it. You adopt the catalog in one of two ways
([ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md), D1):

| | Vendor | Fork |
|---|---|---|
| How | pull components by tag into your own Atmos repo | fork or clone this repo |
| Your stacks live in | your repo | `stacks/deploy/<adopter>/` |
| Taking a new release | bump the tag and pull again | merge the release tag |
| You get | the components and, if you pull them, their catalog entries | everything: components, catalog entries, policies and CI |

A fork keeps the OPA policies and the tests. If you vendor, the components'
own input validation still applies, but the policies and CI are yours to bring.

## Vendor by tag

[`examples/consumer/vendor.yaml`](../examples/consumer/vendor.yaml) is a
manifest to copy to the root of your repo. It pulls `aws/tfstate-backend` and
`aws/network`, each with its catalog entry (the secure defaults):

```bash
atmos vendor pull                          # everything in vendor.yaml
atmos vendor pull -c aws/network           # one component
```

`v0.6.0` is the first release with these components. Pin to a tag, never a
branch.

Then import the entry and set what only your stack knows:

```yaml
# stacks/deploy/dev.yaml, in your repo
import:
  - catalog/aws/network
components:
  terraform:
    aws/network:
      vars:
        name: acme-dev
        vpc_cidr: 10.10.0.0/16
        flow_logs:
          bucket_name: acme-dev-flow-logs
```

Each component is self-contained: it has no `../` paths, remote-state lookups
or role assumption. Credentials come from your environment. Start with remote
state ([`bootstrap.md`](bootstrap.md)); [`sandbox.md`](sandbox.md) is a whole
stack to copy from.

Commit the vendored files or ignore them, as your repo prefers. Either way,
don't edit them: the next pull overwrites them. Lock files aren't shipped, so
`init` resolves your own.

## Choosing the engine

Components run on both Terraform and OpenTofu, at the versions in
[`versions.md`](versions.md). Pick one in your `atmos.yaml`:

```yaml
components:
  terraform:
    command: tofu   # or "terraform"
```

## Upgrading

Read the release notes, bump `version` in `vendor.yaml`, pull, and review the
plan. Before 1.0, a minor release can have breaking changes.

## Coming from v0.5.0 or earlier

Those releases shipped stack configuration for Cloud Posse components, vendored
just in time. They stay available at their tags. There's no in-place upgrade to
the components here: see [`sandbox.md`](sandbox.md#coming-from-the-legacy-components)
for `vpc` and `tfstate-backend`, and [ADR 0002](adr/0002-retire-organization-tier.md)
for the AWS Organization ones.
