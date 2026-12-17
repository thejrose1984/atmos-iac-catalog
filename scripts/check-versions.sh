#!/usr/bin/env bash
# Deterministic version-policy lint (offline; ADR 0001, D4 and D5).
#
# `.tool-versions` is the source of truth for the engines. This checks that:
#   1. .tool-versions pins exact Terraform and OpenTofu patches;
#   2. the legacy overlays pin each engine's minor and AWS at ~> MAJOR.MINOR,
#      with OpenTofu's pin alone in overlays/opentofu.tofu;
#   3. every legacy component has a component.yaml (a pinned, vendored source);
#   4. every deploy stack's dependencies.tools matches .tool-versions exactly;
#   5. every catalog-owned component (components/terraform/{aws,azure,gcp}/*)
#      follows the D4 convention: versions.tf holds the only
#      required_providers block and Terraform's required_version at the
#      pinned minor; opentofu.tofu holds only OpenTofu's required_version at
#      its pinned minor; no other .tofu file; and each provider has one
#      catalog-wide constraint of the form ~> MAJOR.MINOR (D5).
set -euo pipefail

fail=0
ok() { echo "  - OK   $1"; }
bad() { echo "  - FAIL $1"; fail=1; }

echo "== Version policy lint =="

tool() { awk -v t="$1" '$1 == t { print $2 }' .tool-versions; }
tf=$(tool terraform)
tofu=$(tool opentofu)
semver='^[0-9]+\.[0-9]+\.[0-9]+$'

# 1. Exact engine pins.
[[ "$tf" =~ $semver ]] && ok ".tool-versions pins terraform $tf" \
  || bad ".tool-versions must pin an exact 'terraform x.y.z'"
[[ "$tofu" =~ $semver ]] && ok ".tool-versions pins opentofu $tofu" \
  || bad ".tool-versions must pin an exact 'opentofu x.y.z'"
tf_minor=${tf%.*}
tofu_minor=${tofu%.*}

# Every other tool: an exact version (the tag's `v` allowed) and, in
# atmos.yaml, an alias to its Aqua package (D5).
while read -r name ver extra; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  [[ "$name" == terraform || "$name" == opentofu ]] && continue
  if [[ -n "$extra" || ! "$ver" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    bad ".tool-versions: '$name $ver${extra:+ $extra}' must be one exact version (x.y.z or vx.y.z)"
  elif ! grep -qE "^[[:space:]]+$name:[[:space:]]*[^[:space:]]+/[^[:space:]]+" atmos.yaml 2>/dev/null; then
    bad ".tool-versions pins $name but atmos.yaml's toolchain.aliases has no '$name: <aqua package>'"
  else
    ok ".tool-versions pins $name $ver"
  fi
done <.tool-versions

# required_version value from an HCL file (first match).
req_version() {
  sed -nE 's/^[[:space:]]*required_version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$1" | head -1
}

# 2. Legacy overlays.
overlay=overlays/catalog-versions.tf
tofu_overlay=overlays/opentofu.tofu
v=$(req_version "$overlay")
[[ "$v" == "~> ${tf_minor}.0" ]] && ok "$overlay requires Terraform $v" \
  || bad "$overlay must set required_version = \"~> ${tf_minor}.0\" (has '${v}')"
aws=$(awk '/aws[[:space:]]*=/{f=1} f && /version[[:space:]]*=/{gsub(/.*=[[:space:]]*"|".*/,""); print; exit}' "$overlay")
[[ "$aws" =~ ^~\>\ [0-9]+\.[0-9]+$ ]] && ok "$overlay constrains aws to $aws" \
  || bad "$overlay must constrain aws to '~> MAJOR.MINOR' (has '${aws}')"
if [[ -f "$tofu_overlay" ]]; then
  v=$(req_version "$tofu_overlay")
  [[ "$v" == "~> ${tofu_minor}.0" ]] && ok "$tofu_overlay requires OpenTofu $v" \
    || bad "$tofu_overlay must set required_version = \"~> ${tofu_minor}.0\" (has '${v}')"
  grep -q 'required_providers' "$tofu_overlay" \
    && bad "$tofu_overlay must not declare required_providers (D4)"
else
  bad "$tofu_overlay is missing (OpenTofu's pin for legacy components, D4)"
fi

shopt -s nullglob

# 3. Legacy components: a pinned, vendored source.
for d in components/terraform/*/; do
  case "$d" in components/terraform/aws/|components/terraform/azure/|components/terraform/gcp/) continue ;; esac
  [[ -f "$d/component.yaml" ]] && ok "${d} has component.yaml" \
    || bad "${d} is missing component.yaml (legacy components are vendored)"
done

# 4. Deploy stacks declare the pinned engines for the managed toolchain.
for s in $(find stacks/deploy -name '*.yaml' | sort); do
  grep -q '^dependencies:' "$s" || continue
  for pair in "terraform:$tf" "opentofu:$tofu"; do
    t=${pair%%:*}; want=${pair#*:}
    if grep -Eq "^[[:space:]]+${t}:[[:space:]]+\"${want//./\\.}\"" "$s"; then
      ok "${s} declares ${t} ${want}"
    else
      bad "${s} must declare ${t}: \"${want}\" under dependencies.tools"
    fi
  done
done

# 5. Catalog-owned components: the D4 convention and D5 constraints.
# provider|constraint|file, one line per provider seen (bash 3.2 has no
# associative arrays, and macOS still ships it).
seen=$(mktemp)
trap 'rm -f "$seen"' EXIT
for d in components/terraform/aws/*/ components/terraform/azure/*/ components/terraform/gcp/*/; do
  d=${d%/}
  vf="$d/versions.tf"
  of="$d/opentofu.tofu"
  if [[ ! -f "$vf" ]]; then bad "$d is missing versions.tf"; continue; fi
  if [[ ! -f "$of" ]]; then bad "$d is missing opentofu.tofu"; continue; fi

  v=$(req_version "$vf")
  [[ "$v" == "~> ${tf_minor}.0" ]] && ok "$vf requires Terraform $v" \
    || bad "$vf must set required_version = \"~> ${tf_minor}.0\" (has '${v}')"
  v=$(req_version "$of")
  [[ "$v" == "~> ${tofu_minor}.0" ]] && ok "$of requires OpenTofu $v" \
    || bad "$of must set required_version = \"~> ${tofu_minor}.0\" (has '${v}')"

  # opentofu.tofu holds only the version pin.
  extra=$(grep -Ev '^[[:space:]]*(#.*)?$|^[[:space:]]*terraform[[:space:]]*\{[[:space:]]*$|^[[:space:]]*required_version[[:space:]]*=|^[[:space:]]*\}[[:space:]]*$' "$of" || true)
  [[ -z "$extra" ]] || bad "$of must hold only terraform { required_version } (D4)"
  for f in "$d"/*.tofu; do
    [[ "$f" == "$of" ]] || bad "$f: the only .tofu file allowed is opentofu.tofu (D4)"
  done

  # required_providers only in versions.tf.
  n=$(grep -l 'required_providers' "$d"/*.tf | wc -l | tr -d ' ')
  [[ "$n" == 1 ]] && grep -q 'required_providers' "$vf" \
    || bad "$d: required_providers must appear once, in versions.tf (D4)"

  # Lock files are not committed (D4).
  [[ -e "$d/.terraform.lock.hcl" ]] && git ls-files --error-unmatch "$d/.terraform.lock.hcl" >/dev/null 2>&1 \
    && bad "$d/.terraform.lock.hcl is committed; lock files are not (D4)"

  # One catalog-wide constraint per provider, ~> MAJOR.MINOR.
  while IFS='|' read -r name ver; do
    [[ -n "$name" ]] || continue
    if [[ ! "$ver" =~ ^~\>\ [0-9]+\.[0-9]+$ ]]; then
      bad "$vf: $name must be constrained as '~> MAJOR.MINOR' (has '$ver')"
    else
      prev=$(awk -F'|' -v n="$name" '$1 == n { print $2 "|" $3; exit }' "$seen")
      if [[ -z "$prev" ]]; then
        echo "$name|$ver|$vf" >>"$seen"
      elif [[ "${prev%%|*}" != "$ver" ]]; then
        bad "$vf: $name is '$ver' but ${prev#*|} has '${prev%%|*}' (one catalog-wide constraint, D5)"
      fi
    fi
  done < <(awk '
    /required_providers[[:space:]]*\{/ { inrp=1; next }
    inrp && /^[[:space:]]*[a-z0-9_-]+[[:space:]]*=[[:space:]]*\{/ { name=$1; next }
    inrp && name && /version[[:space:]]*=/ { v=$0; sub(/.*=[[:space:]]*"/,"",v); sub(/".*/,"",v); print name "|" v; name="" }
  ' "$vf")
done
while IFS='|' read -r name ver _; do
  ok "catalog-wide constraint: $name $ver"
done <"$seen"
owned_aws=$(awk -F'|' '$1 == "aws" { print $2; exit }' "$seen")
if [[ -n "$owned_aws" && "$owned_aws" != "$aws" ]]; then
  bad "catalog-owned aws is '$owned_aws' but $overlay has '$aws'; keep them equal (D5)"
fi

# 6. Atmos: the workflows install atmos.yaml's `use`, and validate.yml's engines
#    matrix runs exactly `use` and the floor in `require` (D5).
use=$(sed -nE 's/^[[:space:]]+use:[[:space:]]*"?([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' atmos.yaml | head -1)
floor=$(sed -nE 's/^[[:space:]]+require:[[:space:]]*"?>=[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' atmos.yaml | head -1)
if [[ -z "$use" || -z "$floor" ]]; then
  bad "atmos.yaml must set version.use \"x.y.z\" and version.constraint.require \">= x.y.z\""
else
  ok "atmos.yaml: use $use, floor $floor"
  for wf in .github/workflows/*.yml; do
    [[ -f "$wf" ]] || continue
    while read -r v; do
      [[ "$v" == "$use" ]] || bad "$wf installs Atmos $v but atmos.yaml's version.use is $use"
    done < <(sed -nE 's/^[[:space:]]+atmos-version:[[:space:]]*"?([0-9][^"[:space:]]*)"?.*/\1/p' "$wf")
  done
  matrix=$(sed -nE 's/^[[:space:]]+atmos:[[:space:]]*\[(.*)\].*/\1/p' .github/workflows/validate.yml 2>/dev/null | tr -d '" ' | head -1)
  if [[ "$matrix" == "$use,$floor" ]]; then
    ok "validate.yml test-engines matrix runs Atmos $use and the floor $floor"
  else
    bad "validate.yml's test-engines matrix atmos must be [\"$use\", \"$floor\"] (has [${matrix}])"
  fi
fi

if [[ $fail -ne 0 ]]; then
  echo "Version policy lint FAILED"
  exit 1
fi
echo "Version policy lint passed"
