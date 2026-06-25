#!/usr/bin/env bash
# EXECUTE the version-governance override merge and prove it actually holds —
# the "executed, not grepped" companion to check-versions.sh.
#
# check-versions.sh asserts the overlay *text* exists; this script vendors a real
# component, copies the overlay in as a Terraform override file, and runs
# `terraform init`/`validate` under the pinned engine, then reads the resulting
# lock file to prove the AWS provider resolved under the `~> 5.0` cap (5.x, not
# 6.x). If an upstream bump or a malformed override ever broke the merge, this
# fails — the grep never would.
#
# Needs network (vendor pull + provider registry) but NO AWS account: it swaps in
# the credential-free sandbox provider (overlays/sandbox-provider.tf) so
# init/validate need no credentials. Run via `make govcheck` or in CI.
set -euo pipefail

COMPONENT="${1:-vpc-flow-logs-bucket}"
STACK="${2:-plat-use1-sandbox}"
DIR="components/terraform/$COMPONENT"

echo "== Override-merge execution check ($COMPONENT @ $STACK) =="

atmos vendor pull -c "$COMPONENT"
cp overlays/catalog-versions.tf "$DIR/catalog-versions_override.tf"
# Credential-free provider so init/validate need no AWS account or role.
rm -f "$DIR/provider.tf" "$DIR/providers.tf"
cp overlays/sandbox-provider.tf "$DIR/sandbox-provider.tf"

# init (under the merged constraint) + validate, on the pinned toolchain engine.
atmos terraform validate "$COMPONENT" -s "$STACK"

lock="$DIR/.terraform.lock.hcl"
[[ -f "$lock" ]] || { echo "FAIL no .terraform.lock.hcl produced ($lock)"; exit 1; }

# Pull the resolved aws provider version out of the lock file.
aws_ver=$(awk '
  /provider "registry.terraform.io\/hashicorp\/aws"/ { f=1 }
  f && /version[[:space:]]*=/ { gsub(/[" ]/,""); split($0,a,"="); print a[2]; exit }
' "$lock")

echo "  - resolved aws provider: ${aws_ver:-<none>}"
if [[ "$aws_ver" =~ ^5\. ]]; then
  echo "OK   override merged: aws resolved to ${aws_ver} (~> 5.0 cap holds; 6.x excluded)"
else
  echo "FAIL aws resolved to '${aws_ver}' — expected 5.x. The override cap is not being applied."
  exit 1
fi
echo "Override-merge check passed"
