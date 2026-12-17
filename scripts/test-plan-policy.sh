#!/usr/bin/env bash
# Runs the plan policy (stacks/schemas/opa/plan/) on real plans from the
# current engine: the write-only fixture must pass and the plain-secret one
# must be refused (ADR 0001, D17). No cloud account: dummy credentials, and an
# endpoint nothing listens on, so a stray call fails instead of reaching AWS.
set -euo pipefail

export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_EC2_METADATA_DISABLED=true
export AWS_ENDPOINT_URL=http://127.0.0.1:1 AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
unset AWS_PROFILE AWS_SESSION_TOKEN

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for c in write-only plain-secret; do
  atmos terraform generate planfile "test-$c" -s ci-use1-test --format json --file "$tmp/$c.json"
done

engine=$(jq -r '.terraform_version' "$tmp/write-only.json")
echo "Plans from ${ATMOS_COMPONENTS_TERRAFORM_COMMAND:-terraform} $engine"

./scripts/policy.sh plan test/write-only "$tmp/write-only.json"

if ./scripts/policy.sh plan test/plain-secret "$tmp/plain-secret.json" >"$tmp/out"; then
  echo "FAIL the plain-secret fixture passed the plan policy"; exit 1
fi
got=$(sed -nE 's/^  - ([^ ]+): ([^ ]+) would be stored.*/\1 \2/p' "$tmp/out" | sort)
want=$(printf '%s\n' \
  'aws_secretsmanager_secret_version.this secret_string' \
  'random_password.this bcrypt_hash' \
  'random_password.this result')
if [[ $got != "$want" ]]; then
  echo "FAIL the plain-secret fixture was refused for other reasons:"; cat "$tmp/out"; exit 1
fi
echo "OK   plain-secret fixture refused, as expected:"; sed -n 's/^  - /       /p' "$tmp/out"
