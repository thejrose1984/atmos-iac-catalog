# Single-account "sandbox" provider overlay (SIMPLE / SINGLE-ACCOUNT DEPLOYMENTS).
#
# The vendored Cloud Posse components ship a provider.tf that ASSUMES A ROLE
# derived from the `account-map` component's remote state — the multi-account
# reference architecture. A single-account project (a sandbox, a personal
# account, or a lean single-account prod) has no AWS Organization, no
# account-map, and no role to assume, so that provider chain cannot initialize.
#
# `make sandbox-plan` deletes that provider.tf and drops THIS file in its place
# so the component talks to AWS with your AMBIENT credentials, in the account
# those credentials belong to, with NO role assumption. This is the same
# mechanism the Floci overlay uses (delete + replace), which is why it lives in
# a Makefile step rather than a native Atmos mixin (mixins cannot delete files).
#
# Nothing account-specific is hard-coded: credentials resolve from the standard
# AWS sources (env vars, shared config/SSO, instance profile), and the region
# comes from the stack's `region` var — which every Cloud Posse AWS component in
# this catalog already exposes. So the same overlay works for anyone.
#
# This is the deliberate trade-off of the sandbox tier: you give up the
# multi-account guardrails (cross-account roles, account-map) in exchange for a
# zero-Organization on-ramp. Graduate to the org tier (stacks/deploy/foundation.yaml)
# when you need them — see docs/sandbox.md.

provider "aws" {
  region = var.region
}
