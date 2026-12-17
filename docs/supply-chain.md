# Image supply chain

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decision D16. The ADR records the decisions: Ratify behind Gatekeeper on all
three clouds, digest-pinned and signed images on SOC 2 stacks, catalog images
trusted by digest, and public registries still allowed. This note records how
the components meet them, with the per-cloud facts they rest on. It can change
as the components are built, but a change that contradicts those decisions needs
a new ADR.

## Why Ratify

Each cloud's documentation, checked 2026-12-15:

- **EKS** has no built-in image signature check.
- **AKS Image Integrity** is a preview, audit-only, and supports only
  Notation signatures. Microsoft says it isn't for production and will
  change at general availability. Microsoft also documents Ratify with a
  custom Azure Policy definition whose effect is `deny`, which is what the
  catalog uses.
- **GKE Binary Authorization's** Sigstore check runs as continuous
  validation. That logs non-conforming Pods after they are deployed, and it
  works only with Artifact Registry.

Gatekeeper's documentation lists Ratify as a community external data
provider. Its current release is 1.4.9 (2026-11-26, chart 1.15.10); the
latest 2.0 pre-release is v2.0.0-beta.2 (2026-09-18), from Ratify's GitHub
releases, checked 2026-12-15.

## Chart settings

The run on Floci
([evidence](adr/0001-evidence.md#ratify-with-gatekeeper-on-floci-2026-12-15))
settled these, against the chart's defaults:

| Setting | Default | Catalog |
|---|---|---|
| `provider.enableMutation` | `true` | `false`: `K8sImageDigests` must see tags, and an outage must not reach unconstrained namespaces |
| `replicaCount` | 1 | 2 or more, spread across zones, with a PodDisruptionBudget |
| `featureFlags.RATIFY_EXPERIMENTAL_HIGH_AVAILABILITY` | `false` | `false`: two replicas work without it |
| `cosign.tLogVerify` | `true` | `false` unless the adopter uses Rekor or keyless signing |
| `cosignKeys`, `notationCerts` | empty | from `image_signing` |
| `featureFlags.RATIFY_CERT_ROTATION` | `false` | `true`, so the provider's TLS certificates rotate |

The constraint is Ratify's own `RatifyVerification` template
(`library/default/template.yaml` at the pinned release), which checks
containers, init containers and ephemeral containers and denies on a
system error, which is what makes it fail closed.

## Signing

The adopter's CI signs every image after the build with a key in the
cloud's key service: AWS Signer or a KMS key, Key Vault, or Cloud KMS. The
adopter guide shows the three setups. `image_signing` holds the verifiers
(`cosign`, `notation` or both) and their public keys or certificates in a
ConfigMap.

## Trusted catalog images

`compliance/trusted-images.yaml` lists the images the catalog's components
deploy (Gatekeeper, Ratify, Velero and its plugins, External Secrets
Operator) by digest. Where upstream publishes a signature, CI verifies it
with `cosign` or `notation` before a digest is added; where it doesn't, the
digest is reviewed in the bump PR. An adopter who mirrors them may instead
re-sign them with its own key. The platforms' system namespaces
(`kube-system` and the platform agents' namespaces) are excluded, each
listed in `compliance/exceptions.yaml` or, for the adopter's agents, in
`compliance/exceptions.d/<adopter>.yaml` (ADR D1, D6).

## Ratify's availability

On SOC 2 stacks the constraint fails closed, so Ratify runs with at least
two replicas spread across zones, a PodDisruptionBudget and its
verification cache. Gatekeeper itself fails closed there too (ADR D6).

## CI

The in-cluster tests (PR 6) push a test image to a local OCI registry
container, sign it with a throwaway key using `cosign` and `notation`, and
check on each emulator's k3s cluster that:

- the signed digest is admitted;
- an unsigned image, a tag-only reference and an image signed by an
  untrusted key are each denied;
- an image is denied while Ratify is unavailable.

The registry image is pinned by digest in its emulator component under
`stacks/catalog/emulator/` and
preloaded for the no-internet job (ADR D7). A verifier the registry can't
serve is an emulator gap with an expiry. The AKS Azure Policy path can't
run on floci-az, which has no Azure Policy add-on (ADR D6).
