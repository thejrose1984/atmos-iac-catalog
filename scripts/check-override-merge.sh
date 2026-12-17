#!/usr/bin/env bash
# EXECUTE the legacy version-override merge and prove it holds, on both
# engines: the "executed, not grepped" companion to check-versions.sh.
#
# It vendors a real legacy component and runs `atmos terraform validate` (init
# + validate) in the sandbox stack under each pinned engine. Atmos writes the
# version policy's override files (stacks/catalog/versions/legacy.yaml:
# catalog-versions_override.tf, read by both engines, and
# opentofu_override.tofu, read only by OpenTofu) and the single-account
# provider before init. The script then reads the lock file to prove the AWS
# provider resolved inside the policy's constraint (ADR 0001, D5). If an
# upstream bump or a malformed override broke the merge, this fails; the grep
# never would.
#
# Needs network (vendor pull + provider registries) but NO AWS account: the
# sandbox stack's single-account provider needs no role, and init and validate
# make no AWS calls. Run via `atmos catalog govcheck` or in CI.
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

# The policy's aws constraint, "~> MAJOR.MINOR", as Atmos will generate it.
want=$(atmos describe component "$COMPONENT" -s "$STACK" --format json \
  | jq -r '.generate["catalog-versions_override.tf"]' \
  | awk '/aws[[:space:]]*=/{f=1} f && /version[[:space:]]*=/{gsub(/.*=[[:space:]]*"|".*/,""); print; exit}')
[[ "$want" =~ ^~\>\ [0-9]+\.[0-9]+$ ]] || { echo "FAIL no aws constraint generated for $COMPONENT in $STACK"; exit 1; }
want_major=$(sed -E 's/~> ([0-9]+)\.([0-9]+)/\1/' <<<"$want")
want_minor=$(sed -E 's/~> ([0-9]+)\.([0-9]+)/\2/' <<<"$want")

echo "== Override-merge execution check ($COMPONENT @ $STACK; aws $want) =="

atmos vendor pull -c "$COMPONENT"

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
  for f in catalog-versions_override.tf opentofu_override.tofu; do
    [[ -f "$DIR/$f" ]] || { echo "FAIL Atmos didn't generate $DIR/$f"; exit 1; }
  done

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
