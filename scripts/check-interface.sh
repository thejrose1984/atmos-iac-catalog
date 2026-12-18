#!/usr/bin/env bash
# The shared cluster interface (ADR 0001, D3). Offline.
#
#   check-interface.sh           every cluster component has an exact copy of
#                                variables.shared.tf, and every backup-storage
#                                and tfstate-backend component the same
#                                kms_rotation_days
#   check-interface.sh --write   copy variables.shared.tf to each cluster
#                                component
#
# An exact copy means the same names, types and defaults. A component that
# doesn't exist yet is skipped.
set -euo pipefail

root=components/terraform
source_file=$root/test/cluster-interface/variables.shared.tf
[[ -f "$source_file" ]] || { echo "FAIL $source_file is missing"; exit 1; }

# block NAME FILE...: the `variable "NAME"` block, up to its closing brace.
block() {
  local name=$1; shift
  awk -v start="variable \"$name\" {" '$0 == start { f = 1 } f { print } f && /^}/ { exit }' "$@"
}

fail=0 found=0
for c in aws/eks azure/aks gcp/gke; do
  [[ -d "$root/$c" ]] || continue
  found=$((found + 1)) copy="$root/$c/variables.shared.tf"
  if [[ "${1:-}" == --write ]]; then cp "$source_file" "$copy"; echo "wrote $copy"; continue; fi
  if [[ ! -f "$copy" ]]; then echo "FAIL $copy is missing; run: ./scripts/check-interface.sh --write"; fail=1
  elif ! diff -u "$source_file" "$copy"; then echo "FAIL $copy differs from $source_file; run: ./scripts/check-interface.sh --write"; fail=1
  else echo "OK   $copy"; fi
done
[[ "${1:-}" == --write ]] && exit 0

want=$(block kms_rotation_days "$source_file")
[[ -n "$want" ]] || { echo "FAIL $source_file has no kms_rotation_days"; exit 1; }
shopt -s nullglob
for d in "$root"/{aws,azure,gcp}/{backup-storage,tfstate-backend}; do
  [[ -d "$d" ]] || continue
  found=$((found + 1)) files=("$d"/*.tf)
  if [[ ${#files[@]} -eq 0 || "$(block kms_rotation_days "${files[@]}")" != "$want" ]]; then
    echo "FAIL $d must declare kms_rotation_days exactly as $source_file does"; fail=1
  else echo "OK   $d kms_rotation_days"; fi
done

[[ $found -gt 0 ]] || echo "No cluster, backup-storage or tfstate-backend components yet; nothing to compare."
exit $fail
