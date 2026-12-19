#!/usr/bin/env bash
# Tests for check-interface.sh on small trees in a temp directory. Offline.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
src=components/terraform/test/cluster-interface/variables.shared.tf
failures=0

# expect pass|fail NAME TEXT EDIT: run the lint after EDIT; its output must
# contain TEXT.
expect() {
  local want=$1 name=$2 text=$3 edit=$4 t="$root/$2" got out
  mkdir -p "$t/$(dirname $src)" "$t"/components/terraform/{aws/eks,gcp/gke,aws/backup-storage}
  cp "$repo/$src" "$t/$src"
  cp "$repo/$src" "$t/components/terraform/aws/eks/"; cp "$repo/$src" "$t/components/terraform/gcp/gke/"
  awk '/^variable "kms_rotation_days"/ { f = 1 } f { print } f && /^}/ { exit }' "$repo/$src" >"$t/components/terraform/aws/backup-storage/variables.tf"
  out=$(cd "$t/components/terraform" && eval "$edit" && cd "$t" && "$repo/scripts/check-interface.sh" 2>&1) && got=pass || got=fail
  if [[ $got == "$want" ]] && grep -qF -- "$text" <<<"$out"; then echo "ok   $name ($got)"
  else echo "FAIL $name: expected $want with \"$text\", got $got"; sed 's/^/    /' <<<"$out"; failures=$((failures + 1)); fi
}

expect pass good 'OK   components/terraform/gcp/gke/variables.shared.tf' ':'
expect pass no-components 'nothing to compare' 'rm -rf aws gcp'
expect fail missing-copy 'aws/eks/variables.shared.tf is missing' 'rm aws/eks/variables.shared.tf'
expect fail other-default 'gcp/gke/variables.shared.tf differs' 'sed -i.bak "s/= 365/= 90/" gcp/gke/variables.shared.tf'
expect fail other-type 'gcp/gke/variables.shared.tf differs' 'sed -i.bak "s/= number/= string/" gcp/gke/variables.shared.tf'
expect fail backup-missing-input 'backup-storage must declare kms_rotation_days' 'echo > aws/backup-storage/variables.tf'
expect fail backup-other-default 'backup-storage must declare kms_rotation_days' 'sed -i.bak "s/= 365/= 90/" aws/backup-storage/variables.tf'
expect fail backup-empty 'backup-storage must declare kms_rotation_days' 'rm aws/backup-storage/variables.tf'
expect fail state-backend-other-default 'tfstate-backend must declare kms_rotation_days' 'mkdir -p gcp/tfstate-backend && sed "s/= 365/= 730/" aws/backup-storage/variables.tf >gcp/tfstate-backend/variables.tf'
expect pass state-backend-same 'OK   components/terraform/gcp/tfstate-backend kms_rotation_days' 'mkdir -p gcp/tfstate-backend && cp aws/backup-storage/variables.tf gcp/tfstate-backend/'
expect fail network-other-default 'aws/network must declare zone_count' 'mkdir -p aws/network && sed "s/= 3$/= 2/" aws/eks/variables.shared.tf >aws/network/variables.tf'
expect fail network-missing-rotation 'aws/network must declare kms_rotation_days' 'mkdir -p aws/network && sed "s/kms_rotation_days/rotation/" aws/eks/variables.shared.tf >aws/network/variables.tf'
expect pass network-same 'OK   components/terraform/gcp/network zone_count' 'mkdir -p gcp/network && cp gcp/gke/variables.shared.tf gcp/network/variables.tf'
expect pass write-repairs 'OK   components/terraform/aws/eks/variables.shared.tf' 'rm aws/eks/variables.shared.tf; (cd ../..; "$repo/scripts/check-interface.sh" --write >/dev/null)'

[[ $failures -eq 0 ]] || { echo "$failures interface test(s) failed"; exit 1; }
echo "All interface lint tests passed"
