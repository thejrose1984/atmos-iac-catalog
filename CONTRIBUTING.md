# Contributing

Before merging, follow the [PR evidence checklist](docs/pr-evidence.md).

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
2. Every Wednesday evening (US Eastern), release-please opens or updates a
   **Release PR** (version bump + CHANGELOG) with what has merged since the
   last release.
3. Merge the Release PR. The next run tags `vX.Y.Z` and publishes the GitHub
   Release; to release right away, run the `release-please` workflow by hand
   from `main`.

Consumers then pin their `vendor.yaml` to the new tag.

## Before you push

```bash
atmos catalog validate   # stacks, workflows (actionlint), HCL formatting
atmos catalog lint       # version policy and its tests, OPA tests, workflow rule
atmos catalog test       # the mocked test fixtures (atmos terraform test + lint)
```
