# Release regression runbook (ADR 0001 D8 and D10)

Use Linux, Python 3.12 with libseccomp2, Git, Node 24 (CI pins 24.24.0), npm and the
catalog's Atmos version. Prepare the inputs once with network access from
the repository root. Use fresh directories for an upgrade.

```sh
npm ci --prefix scripts/release --ignore-scripts --no-audit --no-fund
git clone --no-checkout https://github.com/actions/create-github-app-token.git .tools/release/app
git clone --no-checkout https://github.com/googleapis/release-please-action.git .tools/release/release
```

Run `atmos catalog test-release` offline with Atmos already installed.
The read-only PR job prepares the same sources with shallow checkouts.
For library scenarios alone run `python3 scripts/release/offline.py`.
The launcher clears inherited credentials, denies new sockets with seccomp
and limits Node file access to test inputs and a disposable directory.
The action cases use a generated key, fake runner files and mocked fetch.
They never run as workflow actions. Missing sources are a failure.

On a bump, review both upstream diffs, including dist, metadata, lockfiles
and runtime. In the same reviewed change update the production action SHAs
in `.github/workflows/release-please.yml`, the checkout refs in
`.github/workflows/test-release.yml` and the matching fixture pins in
`scripts/release/offline.py` and `scripts/release/workflow.cjs`.
Check the logged entry point SHA-256 against the reviewed tree. Git fsck and
archive check the pinned objects independently of working files. This does
not prove a reproducible upstream build. Match the release action lock's
release-please version in package.json and manifest.cjs, regenerate the npm
lock with scripts disabled and review its integrity changes. Compare old and
new token outputs, permission requests, errors, PR body/title and release
version/SHA before accepting fixture changes. The real release action covers
failure paths. Successful release scenarios exercise its locked library with
an in-memory GitHub client and a fixed 0.6.0 baseline.

## Release authority and recovery

Only the owner authorizes release by reviewing and approving the
atmos-iac-catalog[bot] Release PR after all required checks, review and
signature gates. Release Please recognizes merged PRs by metadata and
labels. It cannot prove owner approval. Compare the main commits, release
PR title/body, manifest, changelog, pending labels and reviewed SHA before
merge and again before publication. Stop on unexpected changes. Check
merged PR bodies for BEGIN_COMMIT_OVERRIDE and BEGIN_VERSION_OVERRIDE.
The reviewed PR history through #96 showed no intentional use. The current
library honors overrides by default, so mutable bodies can change intent.
Recommend owner approval of ignore-pull-request-overrides in a separate
policy change. The test evaluates it in memory only. It would not protect
the Release PR's own title or body.

For stale notes, check the main head, App installation scope and workflow
errors. Restore missing credentials through the owner, never broaden the
token. Reproduce failures offline and correct via reviewed PR. A main run
can publish an already merged candidate. Require explicit owner clearance
before rerunning. Never force a tag, bypass checks or manually publish to
recover. These tests do not cover the emulator gates (#82 and #87).

After an independently approved publication, use a current GitHub CLI
(`gh`) authenticated to github.com with read-only access to the upstream
repository and its release attestations. Confirm that `gh release verify`
is available. Run `node scripts/release/evidence.cjs vX.Y.Z APPROVED_MERGE_SHA`.
The check targets github.com even when the shell sets `GH_HOST` to another
host. It verifies immutability, resolves the exact tag
ref to its commit and verifies GitHub's signed release attestation.
Retain the output.
If any check fails, stop adoption, notify the owner and investigate before
a corrective release. Offline tests simulate gh results only. They cannot
prove live rules, bot identity, App installation, signatures or attestations.
