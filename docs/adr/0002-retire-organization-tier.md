# ADR 0002: Retire the AWS Organization components

- **Status:** Accepted (2026-12-18)
- **Date:** 2026-12-18
- **Deciders:** @thejrose1984
- **Settles:** the Organization tier question ADR 0001 (D2) deferred

## Context

The catalog began as a set of vendored Cloud Posse components. Four of them
manage an AWS Organization: `organization`, `organizational-unit`, `account`
and `account-map`. ADR 0001 made them legacy, frozen at their tags, and left
open whether to rewrite them as catalog-owned components or retire them.

- **They're outside the catalog's purpose.** ADR 0001 makes it a catalog for
  secure Kubernetes on AWS, Azure and GCP. No catalog-owned component reads
  or needs them, and Azure and GCP have no counterpart here.
- **They can't be tested.** CI runs only on emulators and mocked tests (ADR
  0001, D7), and Floci doesn't emulate AWS Organizations. They were only ever
  vendored and validated as stack configuration, never planned or applied.
- **They carry an architecture the catalog dropped.** `account-map` exists so
  that other Cloud Posse components can look up roles to assume. Catalog-owned
  components use the identity the stack gives them.

## Decision

Retire all four, without a replacement. The catalog deploys into accounts,
subscriptions and projects the adopter already has; how those are created and
grouped is the adopter's concern.

`stacks/deploy/foundation.yaml`, which deployed the tier, and
`stacks/deploy/example.yaml`, whose components needed `account-map`, go with
them.

## Alternatives considered

- **Rewrite them as catalog-owned components.** Account structure is a
  one-time, high-impact change, and we could only test it with mocks.
- **Keep them as legacy.** They'd keep the vendoring machinery alive for code
  nothing here uses, and nothing alerts on an upstream security fix in them
  (ADR 0001, D2).

## Consequences

- An adopter brings its own accounts, for example from AWS Control Tower or
  its own Terraform. Some controls still expect more than one: audit logs are
  exported to a different account (ADR 0001, D15).
- A repo that already deploys these components keeps them by staying on the
  catalog tag it uses, up to `v0.5.0`, or by vendoring them from Cloud Posse
  directly. Removing them from the catalog destroys nothing that is deployed.
