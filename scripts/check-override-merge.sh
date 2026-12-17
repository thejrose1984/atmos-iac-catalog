#!/usr/bin/env bash
# EXECUTE the legacy version-override merge and prove it holds, on both
# engines: the "executed, not grepped" companion to check-versions.sh.
#
# It vendors a real legacy component, copies the overlays in as override files
# (catalog-versions_override.tf, read by both engines, and
# opentofu_override.tofu, read only by OpenTofu), runs init and validate under
# each pinned engine, and reads the lock file to prove the AWS provider
# resolved inside the overlay's constraint (ADR 0001, D5). If an upstream bump
# or a malformed override broke the merge, this fails; the grep never would.
#
# Needs network (vendor pull + provider registries) but NO AWS account: it
# swaps in the credential-free sandbox provider so init and validate need no
# credentials. Run via `make govcheck` or in CI.
#
# Usage: check-override-merge.sh [component] [stack] [engines...]
#   engines default to "terraform tofu".
set -euo pipefail

COMPONENT="${1:-vpc-flow-logs-bucket}"
STACK="${2:-plat-use1-sandbox}"
shift $(( $# > 2 ? 2 : $# ))
ENGINES=("${@:-terraform}")
[[ $# -gt 0 ]] || ENGINES=(terraform tofu)
DIR="components/terraform/$COMPONENT"

# The overlay's aws constraint, "~> MAJOR.MINOR".
want=$(awk '/aws[[:space:]]*=/{f=1} f && /version[[:space:]]*=/{gsub(/.*=[[:space:]]*"|".*/,""); print; exit}' overlays/catalog-versions.tf)
want_major=$(sed -E 's/~> ([0-9]+)\.([0-9]+)/\1/' <<<"$want")
want_minor=$(sed -E 's/~> ([0-9]+)\.([0-9]+)/\2/' <<<"$want")

echo "== Override-merge execution check ($COMPONENT @ $STACK; aws $want) =="

atmos vendor pull -c "$COMPONENT"
cp overlays/catalog-versions.tf "$DIR/catalog-versions_override.tf"
cp overlays/opentofu.tofu "$DIR/opentofu_override.tofu"
# Credential-free provider so init/validate need no AWS account or role.
rm -f "$DIR/provider.tf" "$DIR/providers.tf"
cp overlays/sandbox-provider.tf "$DIR/sandbox-provider.tf"

for engine in "${ENGINES[@]}"; do
  case "$engine" in
    terraform) registry="registry.terraform.io" ;;
    tofu)      registry="registry.opentofu.org" ;;
    *) echo "unknown engine: $engine"; exit 2 ;;
  esac
  echo "-- $engine"
  # Each engine resolves its own lock file (D4): drop the other engine's.
  rm -rf "$DIR/.terraform" "$DIR/.terraform.lock.hcl"
  ATMOS_COMPONENTS_TERRAFORM_COMMAND="$engine" atmos terraform validate "$COMPONENT" -s "$STACK"

  lock="$DIR/.terraform.lock.hcl"
  [[ -f "$lock" ]] || { echo "FAIL no .terraform.lock.hcl produced ($lock)"; exit 1; }
  got=$(awk -v p="provider \"$registry/hashicorp/aws\"" '
    index($0, p) { f=1 }
    f && /version[[:space:]]*=/ { gsub(/[" ]/,""); split($0,a,"="); print a[2]; exit }
  ' "$lock")
  echo "  - resolved aws provider: ${got:-<none>}"
  major=${got%%.*}; rest=${got#*.}; minor=${rest%%.*}
  if [[ "$major" == "$want_major" && -n "$minor" && "$minor" -ge "$want_minor" ]]; then
    echo "OK   $engine: aws resolved to $got, inside $want"
  else
    echo "FAIL $engine: aws resolved to '${got}', outside $want; the override isn't applied"
    exit 1
  fi
done
echo "Override-merge check passed"
