# Contributing

## Conventional commits (required for releases)

Releases are automated with [release-please](https://github.com/googleapis/release-please),
which derives the next version and changelog from commit messages. Use
[Conventional Commits](https://www.conventionalcommits.org/):

| Prefix | Effect (pre-1.0) | Example |
|---|---|---|
| `feat:` | minor bump (0.1 → 0.2) | `feat: add account-settings component` |
| `fix:` | patch bump (0.1.0 → 0.1.1) | `fix: correct tfstate-backend retention default` |
| `docs:` / `chore:` / `ci:` / `refactor:` | no release | `docs: clarify cold-start order` |
| `feat!:` or `BREAKING CHANGE:` footer | minor pre-1.0 (major at ≥1.0) | `feat!: rename catalog import paths` |

Scopes are encouraged: `feat(vpc): ...`, `fix(versions): ...`.

## Release flow

1. Merge conventional-commit PRs into `main`.
2. release-please opens/updates a **Release PR** (version bump + CHANGELOG).
3. Merge the Release PR → it tags `vX.Y.Z` and publishes the GitHub Release.

Consumers then pin their `vendor.yaml` to the new tag.

## Before you push

```bash
make lint       # version policy (Terraform 1.14.x + AWS provider v5)
make validate   # atmos validate stacks
```
