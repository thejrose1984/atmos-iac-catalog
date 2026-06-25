# Changelog

All notable changes to this catalog are documented here. Consumers pin to git
tags; treat each component's variables/outputs as its public contract.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.5.0](https://github.com/thejrose1984/atmos-iac-catalog/compare/v0.4.0...v0.5.0) (2026-06-25)


### Features

* single-account sandbox on-ramp + executed version governance ([#15](https://github.com/thejrose1984/atmos-iac-catalog/issues/15)) ([ba88431](https://github.com/thejrose1984/atmos-iac-catalog/commit/ba88431082f6009aebfa2a9e5fbb6d39b3d0ef45))

## [0.4.0](https://github.com/thejrose1984/atmos-iac-catalog/compare/v0.3.1...v0.4.0) (2026-06-23)


### Features

* modernize atmos.yaml (toolchain, version pin, masking, stores) ([#13](https://github.com/thejrose1984/atmos-iac-catalog/issues/13)) ([d6f70dc](https://github.com/thejrose1984/atmos-iac-catalog/commit/d6f70dc4a95566acc6c7023d0da10355645af08f))

## [0.3.1](https://github.com/thejrose1984/atmos-iac-catalog/compare/v0.3.0...v0.3.1) (2026-06-20)


### Bug Fixes

* apply version overlay as a Terraform override file ([#10](https://github.com/thejrose1984/atmos-iac-catalog/issues/10)) ([393fd92](https://github.com/thejrose1984/atmos-iac-catalog/commit/393fd92c9fb1c7698e5c17e229845af93e80967b))

## [0.3.0](https://github.com/thejrose1984/atmos-iac-catalog/compare/v0.2.0...v0.3.0) (2026-06-20)


### Features

* local-dev Floci emulator support + overlays/ for HCL file overlays ([#5](https://github.com/thejrose1984/atmos-iac-catalog/issues/5)) ([b885d2b](https://github.com/thejrose1984/atmos-iac-catalog/commit/b885d2bf4c21b479ad459bf027c5e6ffee8baa16))

## [0.2.0](https://github.com/thejrose1984/atmos-iac-catalog/compare/v0.1.0...v0.2.0) (2026-06-19)


### Features

* foundational Atmos IaC catalog with JIT vendoring and version governance ([d69bacb](https://github.com/thejrose1984/atmos-iac-catalog/commit/d69bacbd09e5b12539d2cd193f882ae5bfc137b5))

## [0.1.0] - 2026-06-14

First release. Establishes the catalog model and the foundational ("bootstrap")
layer so projects can be started at any scale.

### Catalog model
- JIT vendoring: no Terraform code is committed; components are pulled at
  pipeline/runtime from pinned upstream sources (`docs/vendoring.md`).
- Version governance: all AWS components standardized on **Terraform 1.14.x**
  and **AWS provider v5** (`~> 5.0`) via a constraints overlay
  (`mixins/catalog-versions.tf`), `.terraform-version`, and a CI policy lint
  (`docs/versions.md`).
- CI: `atmos validate stacks` + version-policy lint on Terraform 1.14.9.

### Components
- **Tier 0 — remote state:** `tfstate-backend` (S3 + DynamoDB) with cold-start
  bootstrap (`docs/bootstrap.md`). Works standalone at any scale.
- **Tier 1 — org/accounts (opt-in):** `organization`, `organizational-unit`,
  `account`, `account-map`. Deploy order:
  `tfstate-backend → organization → organizational-unit → account → account-map`.
- **Tier 3 — workloads (shelved/experimental):** `vpc` + `vpc-flow-logs-bucket`
  (SOC2-oriented; see `docs/soc2-vpc.md`). Present but deprioritized; not yet
  deployable standalone (needs the reference-architecture prerequisites).

### Known limitations
- Components are schema-valid and lint-clean but have not been applied against a
  live AWS account in this repo.
- The Tier-1 `organization`/`organizational-unit` upstreams are early versions
  (`v0.2.0` / `v0.1.0`).

[0.1.0]: https://github.com/thejrose1984/atmos-iac-catalog/releases/tag/v0.1.0
