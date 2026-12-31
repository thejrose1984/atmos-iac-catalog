# Changelog

All notable changes to this catalog are documented here. Consumers pin to git
tags; treat each component's variables/outputs as its public contract.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.6.0](https://github.com/thejrose1984/atmos-iac-catalog/compare/v0.5.0...v0.6.0) (2026-12-31)


### ⚠ BREAKING CHANGES

* the vpc-flow-logs-bucket component, its catalog entry, and the legacy-versions and single-account-provider abstract components are removed. v0.5.0 is the last release with them.
* vpc and tfstate-backend are removed; use aws/network and aws/tfstate-backend. There is no in-place upgrade (docs/sandbox.md); to keep the old ones, stay on v0.5.0.
* organization, organizational-unit, account and account-map are removed, with no replacement. To keep using them, stay on v0.5.0 or vendor them from Cloud Posse. Nothing already deployed is destroyed.
* the Makefile and overlays/ are removed. Use `atmos catalog <task>` in place of `make <target>`; legacy components get their version pins from stacks/catalog/versions/legacy.yaml, and single-account stacks their provider from stacks/catalog/providers/single-account.yaml. The D17 fixture moved from tests/engines/write-only to components/terraform/test/write-only.
* legacy components now require AWS provider ~> 6.75, Terraform ~> 1.17.0 and OpenTofu ~> 1.13.0.

### Features

* add AWS key and state-bucket plan rules and a second-plan drift check ([#35](https://github.com/thejrose1984/atmos-iac-catalog/issues/35)) ([0efe0b8](https://github.com/thejrose1984/atmos-iac-catalog/commit/0efe0b887a089cf8e48ec1318554246bbc8fe7a1))
* add AWS network plan rules and hold networks to the shared inputs ([#39](https://github.com/thejrose1984/atmos-iac-catalog/issues/39)) ([d1a2872](https://github.com/thejrose1984/atmos-iac-catalog/commit/d1a2872cccb2c7139b2a0eba599a33438582f2fb))
* add aws/eks, a private EKS Auto Mode cluster ([#45](https://github.com/thejrose1984/atmos-iac-catalog/issues/45)) ([92fce8d](https://github.com/thejrose1984/atmos-iac-catalog/commit/92fce8d92923a98f2b7a7cb398d28a960fb50763))
* add aws/network, a private VPC with per-zone NAT and flow logs ([#40](https://github.com/thejrose1984/atmos-iac-catalog/issues/40)) ([43654e8](https://github.com/thejrose1984/atmos-iac-catalog/commit/43654e867a6a3ed58270ae4fb13f6e07864f62ba))
* add aws/tfstate-backend and keep Floci CI state in it ([#36](https://github.com/thejrose1984/atmos-iac-catalog/issues/36)) ([e0e0f32](https://github.com/thejrose1984/atmos-iac-catalog/commit/e0e0f3200a3857697965944ce9134de908e1d45f))
* add EKS Auto Mode node pools, disk encryption and network policy controls ([#54](https://github.com/thejrose1984/atmos-iac-catalog/issues/54)) ([5ac45af](https://github.com/thejrose1984/atmos-iac-catalog/commit/5ac45af35924ff1c0de77bc08fc7063277d7a35d))
* add EKS plan rules and the Kubernetes version rule ([#42](https://github.com/thejrose1984/atmos-iac-catalog/issues/42)) ([5c69849](https://github.com/thejrose1984/atmos-iac-catalog/commit/5c6984983d58b6240abce15fe10c379f3c5947be))
* add the shared cluster interface, the CIS Level 1 profile and its mapping check ([#33](https://github.com/thejrose1984/atmos-iac-catalog/issues/33)) ([1c92c8b](https://github.com/thejrose1984/atmos-iac-catalog/commit/1c92c8b86b98fcdf8fc64c3f0c866e4d107948e8))
* encrypt EKS Auto Mode volumes and install snapshot support after node pools ([#55](https://github.com/thejrose1984/atmos-iac-catalog/issues/55)) ([907e2b7](https://github.com/thejrose1984/atmos-iac-catalog/commit/907e2b7dad944a7feb8047eb67abd62c9d5a784c))
* fail overlapping network ranges across the deploy stacks ([#41](https://github.com/thejrose1984/atmos-iac-catalog/issues/41)) ([03d4d45](https://github.com/thejrose1984/atmos-iac-catalog/commit/03d4d45b308e2c2bb9d0e6f4d371d1680d260b5b))
* foundations (ADR 0001 PR 1) ([#24](https://github.com/thejrose1984/atmos-iac-catalog/issues/24)) ([2b0f1c7](https://github.com/thejrose1984/atmos-iac-catalog/commit/2b0f1c7cfa7852680c379cd81ce795aad7ae9bca))
* policy scaffolding (ADR 0001 step 2) ([#32](https://github.com/thejrose1984/atmos-iac-catalog/issues/32)) ([e175cd0](https://github.com/thejrose1984/atmos-iac-catalog/commit/e175cd0cf8d552d1354d864be04809f68fa033a5))
* remove the last legacy component and the vendoring tooling ([#50](https://github.com/thejrose1984/atmos-iac-catalog/issues/50)) ([686f623](https://github.com/thejrose1984/atmos-iac-catalog/commit/686f623661c39010710cb3bc20441584d9484280))
* replace the legacy vpc and tfstate-backend with the AWS components ([#49](https://github.com/thejrose1984/atmos-iac-catalog/issues/49)) ([d2bd130](https://github.com/thejrose1984/atmos-iac-catalog/commit/d2bd1309da241d8950b71829e51c873c6b389d23))
* retire the AWS Organization components ([#48](https://github.com/thejrose1984/atmos-iac-catalog/issues/48)) ([814699d](https://github.com/thejrose1984/atmos-iac-catalog/commit/814699dcf5381a065cbe460fafd61e3c286d0755))
* run the IaC, emulators and tools through Atmos (ADR 0001 step 1b) ([#26](https://github.com/thejrose1984/atmos-iac-catalog/issues/26)) ([8ca1461](https://github.com/thejrose1984/atmos-iac-catalog/commit/8ca1461d3be7a92ff5b4e55744f46c0af2e897d2))
* scope EKS namespace access and secrets, and alert on KMS key changes ([#53](https://github.com/thejrose1984/atmos-iac-catalog/issues/53)) ([b59ca08](https://github.com/thejrose1984/atmos-iac-catalog/commit/b59ca086b72e7c1af2a2097e4a9146fcb371c5da))


### Bug Fixes

* **deps:** bump OpenTofu to 1.13.12 ([#27](https://github.com/thejrose1984/atmos-iac-catalog/issues/27)) ([346bde9](https://github.com/thejrose1984/atmos-iac-catalog/commit/346bde9653975ae3999d5a036928c9a38102125f))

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
