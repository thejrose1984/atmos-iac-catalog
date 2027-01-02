# PR evidence checklist (ADR 0001 D7 and D10)

From a trusted catalog checkout, run `python3 scripts/review-evidence.py 58`
with the PR number. The helper reads public upstream PR, workflow run and check metadata
with GitHub CLI GETs (pull requests, Actions and checks read only). It prints no
review bodies and never fetches or runs PR code. Keep the report private.
Run `python3 scripts/test-review-evidence.py` offline to test the classifications.

| PR | Required Claude job (`review-pr`) | Advisory CodeRabbit |
|---|---|---|
| Same repository, ready | Require success and inspect the summary | Automatic, subject to filters and quota |
| Dependabot | Expected skip, maintainer approval required | May skip for bot eligibility |
| External fork | Expected skip, maintainer approval required | Verify actual coverage, including app access |
| Release Please | Require success, only the exact actor, author, IDs, branch and repository conditions in [ai.yml](../.github/workflows/ai.yml) allow the bot | Release title excluded |
| Draft | Skip, hold until ready | Draft excluded |
| Reopened or synchronized | Reapply the rows above | Recheck actual result |

1. **Bind the evidence.** Record PR, base and full head SHA. Check the
   latest run links, event, app, workflow source and tested revision in GitHub.
   A check on a shared SHA alone cannot identify the PR or prove review.
   Validate and scan run on open, reopen and synchronize, including drafts.
   Ready also triggers Claude. After reopening even on the same SHA, verify
   fresh runs. After a push, rebase or base change, refresh the comparison,
   checks and approval. Discard stale comments and approvals as evidence.
2. **Hold** for missing, pending, ambiguous, failed or unexpected skipped
   required results, unsigned/unverified commits, unresolved findings or
   missing required approval. Verify live protections including `lint`,
   `engines-passed`, `run-trivy` and `review-pr`. The staged
   `integration-passed` and advisory Checkov do not replace them.
   Inspect Claude's file coverage and answers. A quota error cannot excuse
   a required failure. CodeRabbit skips, neutral results, rate limits,
   filtered files and missing summaries give no review evidence for affected
   files. Its completed review is advisory and cannot approve.
3. **Check Actions coverage on every applicable PR**, including bots and
   forks. Inspect CodeQL default setup for a completed Actions analysis
   against the base and its comparative result. A green aggregate alone
   does not establish language coverage. On [#58](https://github.com/thejrose1984/atmos-iac-catalog/pull/58)
   (`4a1ab7d3f0a82596622cc971e5ad7e3608fa493d`), the release workflow
   changed, Claude skipped, CodeRabbit skipped for bot eligibility and
   [CodeQL was neutral](https://github.com/thejrose1984/atmos-iac-catalog/runs/164511438148)
   because main's `/language:actions` configuration was missing on the PR.
   The maintainer approved that head. The result doesn't explain why
   analysis was absent or establish a blanket bot exclusion.
4. **Fill gaps independently.** For any exclusion or incomplete coverage,
   a maintainer reads the entire immutable diff in GitHub. For workflow
   changes inspect the existing actionlint and OPA results and compare the
   completed [offline zizmor reports](workflow-security.md) for base and
   head (#72). Verify scanner inputs and inspect changed callers, action
   SHA and upstream diff, event data, permissions, secrets, release tags
   and artifact provenance. If reports are absent, record the gap and
   document the equivalent manual comparison before proceeding. Never
   run fork code with credentials or promote a run to a privileged event.
   Advisory gaps alone don't fail CI. Hold for unexplained privilege changes
   or incomplete human review. Escalate sensitive findings privately.
5. **Record** the SHAs, run links, exclusions, comparison and human
   disposition for release evidence (#82). Require explicit current-head
   maintainer/code-owner approval on bot and fork PRs. Preserve D10's
   logged owner exception only for the maintainer's own work. Adopters
   retain their own two-person review (#83). Recheck before merge.

## Repeated runs and release evidence

For repeated Actions suites the helper shows run IDs oldest first and
uses the highest run number within the same workflow, PR event, PR and
head. Inspect the earlier results too. Missing PR links on repeated runs,
conflicting suites or an incomplete listing require manual investigation.
A single suite can lack a PR link (as on #58). Always confirm provenance
in GitHub, including rerun attempts within one suite.

**Hold the Release PR** until [D7](adr/0001-multi-cloud-secure-kubernetes.md)
has full emulator end-to-end evidence on its exact head for Terraform and
OpenTofu on every cloud selected from the deploy stacks. In
[validate](../.github/workflows/validate.yml), required `engines-passed`
combines four test and AWS Floci smoke legs with two isolated EKS probes.
Staged `integration-passed` combines the separate four smoke legs with
those same probes. Neither proves dynamic cloud completeness, runtime
admission denial and backup/restore across that matrix. Record gaps and
escalate to the release owner to verify the missing evidence and decide
when to activate the complete gate under #82. Neither a green aggregate
nor owner approval alone satisfies D7.
