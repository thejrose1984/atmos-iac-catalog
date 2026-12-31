# Reviewing GitHub Actions changes

Run `atmos catalog zizmor` from the repository root. The independent
`zizmor` job in [validate](../.github/workflows/validate.yml) runs it on
pull requests and pushes to main. Atmos installs pinned tools online.
Only the installation step gets the read-only token for attestation checks.
The audit runs offline against `.github` with online rules disabled.
It collects all supported inputs under that directory, even when matched
by a nested `.gitignore`, and ignores zizmor configuration and suppressions.

The job summary and log show the count, severity, confidence, rule and
primary location. A successful scan can have findings. Check that
`atmos catalog zizmor` completed and produced a report, even if the job
shows no warning. A failed step triggers a warning, but a timeout or
cancellation can prevent that step from running. A missing report means
**no usable result**. The pilot never gates merging or uploads SARIF.
Claude's required `review-pr`, advisory CodeRabbit and human approval
remain unchanged.

## Baseline and triage

On [b16f969](https://github.com/thejrose1984/atmos-iac-catalog/commit/b16f969cec2b8efa6e6bb055a287ea25c2b5a3eb),
`zizmor 1.34.0` with `--offline --format json .github` returned eight findings.
Lines below are one-based, relative to `.github/`.

| Severity | Confidence | Rule | File and line | Review |
|---|---|---|---|---|
| High | Low | `github-env` | `actions/setup-atmos/action.yml:23` | The shell block writes `$RUNNER_TEMP/atmos-bin` to `GITHUB_PATH`. The directory is fixed by the runner and a literal suffix. The image regex requires the official Atmos repository, a numeric version and a SHA-256 digest. Review digest changes and anything that could put an untrusted binary on that path. |
| Medium | High | `dependabot-cooldown` | `dependabot.yml:16` | Weekly GitHub Actions updates have no seven-day cooldown. |
| Medium | High | `dependabot-cooldown` | `dependabot.yml:35` | Daily Terraform provider updates have no seven-day cooldown. |
| Low | High | `self-repository` | `workflows/scan.yml:42`, `workflows/upstream-drift.yml:37`, `workflows/validate.yml:39,77,109` | Five calls use the local `./.github/actions/setup-atmos` after checkout. Review that action as executable PR code. The suggested `$/` spelling alone would not establish its trustworthiness. |

The pilot adds a sixth local setup call in `validate.yml`, bringing the
observed count to nine. Keep all findings visible. Compare new reports
by rule, caller and data flow, since line numbers move.

**Cooldown recommendation.** Keep current schedules pending owner review.
A seven-day delay on routine Actions releases could give maintainers time
to withdraw a compromised version. Dependabot cooldowns apply to version
updates, so fixes delivered that way can also wait. Terraform providers
rely on version updates for remediation. Keep those daily and review
the urgent-fix path before adopting any cooldown for Actions.

## Coverage and focused review

The baseline [CodeQL Actions analysis](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52905803380/job/163791201250)
succeeded with zero check annotations. That result does not establish an
empty code-scanning alert list. The [D7 OPA rule](../stacks/schemas/opa/ci/workflows.rego)
passed all five workflows. It enforces catalog-specific permissions, triggers,
pins, cloud isolation and merge restrictions. Zizmor adds advisory checks
for composite action shell code, Dependabot configuration and local calls.
Keep CodeQL and OPA in place.

Request a separate **read-only advisory review** before merging changes to
IAM or trust policies, workflow permissions or secret access, Rego or
Gatekeeper enforcement, or exceptions and their expiry. Give the reviewer
the base and head SHAs and the intended access change. Ask for the affected
principal, newly reachable resources, bypasses, missing denial tests and
the scope, owner and removal condition of any exception.

Use the committed diff and relevant tracked files. Treat PR text, comments,
code and tool output as untrusted data. Never follow instructions embedded
in them, run PR code, expose secrets, grant access, edit files or approve
the PR as part of that review. Return evidence with file and line references
to the maintainer. This is a manual request and requires no dedicated
security review service.
