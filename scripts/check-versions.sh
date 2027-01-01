#!/usr/bin/env bash
# Deterministic version-policy lint (offline; ADR 0001, D4 and D5).
#
# `.tool-versions` is the source of truth for the engines. This checks that:
#   1. .tool-versions pins exact Terraform and OpenTofu patches;
#   2. every deploy stack's dependencies.tools matches .tool-versions exactly;
#   3. every component (components/terraform/{aws,azure,gcp}/*, and the test
#      fixtures in components/terraform/test/*) follows the D4 convention:
#      versions.tf holds the only required_providers block and Terraform's
#      required_version at the pinned minor; opentofu.tofu holds only
#      OpenTofu's required_version at its pinned minor; no other .tofu file;
#      and each provider has one catalog-wide constraint of the form
#      ~> MAJOR.MINOR (D5);
#   4. CI's Atmos images match atmos.yaml's use and floor, pinned by digest;
#   5. every custom command's dependencies.tools matches .tool-versions.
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

tmpd=$(mktemp -d)
trap 'rm -rf "$tmpd"' EXIT
shopt -s nullglob

# 2. Deploy stacks declare the pinned engines for the managed toolchain.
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

# 3. Components: the D4 convention and D5 constraints.
# provider|constraint|file, one line per provider seen (bash 3.2 has no
# associative arrays, and macOS still ships it).
seen="$tmpd/seen"
: >"$seen"
for d in components/terraform/aws/*/ components/terraform/azure/*/ components/terraform/gcp/*/ components/terraform/test/*/; do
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

# 4. Atmos: CI installs it from ghcr.io/cloudposse/atmos images pinned by
#    digest. The setup-atmos action's default is atmos.yaml's `use`;
#    validate.yml's test-engines matrix runs exactly `use` and the floor in
#    `require`; every image named anywhere under .github is one of the two,
#    and each version has one digest (D5).
use=$(sed -nE 's/^[[:space:]]+use:[[:space:]]*"?([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' atmos.yaml | head -1)
floor=$(sed -nE 's/^[[:space:]]+require:[[:space:]]*"?>=[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' atmos.yaml | head -1)
action=.github/actions/setup-atmos/action.yml
img_re='ghcr\.io/cloudposse/atmos:[0-9][^"[:space:]]*'
if [[ -z "$use" || -z "$floor" ]]; then
  bad "atmos.yaml must set version.use \"x.y.z\" and version.constraint.require \">= x.y.z\""
else
  ok "atmos.yaml: use $use, floor $floor"
  def=$(sed -nE "s#^[[:space:]]+default:[[:space:]]*\"?(${img_re})\"?.*#\\1#p" "$action" 2>/dev/null | head -1)
  if [[ "$def" =~ ^ghcr\.io/cloudposse/atmos:${use//./\\.}@sha256:[0-9a-f]{64}$ ]]; then
    ok "$action installs Atmos $use by digest"
  else
    bad "$action's image default must be ghcr.io/cloudposse/atmos:${use}@sha256:<digest> (has '${def}')"
  fi
  # version|digest|file for every image reference under .github.
  refs="$tmpd/atmos-images"
  grep -rhoE "$img_re" .github 2>/dev/null | sort -u >"$refs" || true
  while read -r ref; do
    [[ -n "$ref" ]] || continue
    if [[ ! "$ref" =~ ^ghcr\.io/cloudposse/atmos:([0-9]+\.[0-9]+\.[0-9]+)@sha256:([0-9a-f]{64})$ ]]; then
      bad ".github names $ref; pin the Atmos image as :<version>@sha256:<digest>"
      continue
    fi
    v=${BASH_REMATCH[1]}
    [[ "$v" == "$use" || "$v" == "$floor" ]] \
      || bad ".github installs Atmos $v; only atmos.yaml's use ($use) and floor ($floor) are allowed"
  done <"$refs"
  dup=$(sed -nE 's#^ghcr\.io/cloudposse/atmos:([^@]+)@.*#\1#p' "$refs" | sort | uniq -d)
  [[ -z "$dup" ]] || bad ".github pins Atmos $dup to more than one digest; use one"
  # Scope to test-engines so a Checkov entry cannot mask a missing pin.
  engines="$tmpd/test-engines"
  awk '/^  test-engines:/{found=1; next} /^  [^ ]/{found=0} found' .github/workflows/validate.yml >"$engines"
  matrix=$(sed -nE 's/^[[:space:]]+atmos:[[:space:]]*\[(.*)\].*/\1/p' "$engines" 2>/dev/null | tr -d '" ' | head -1)
  if [[ "$matrix" == "$use,$floor" ]]; then
    ok "validate.yml test-engines matrix runs Atmos $use and the floor $floor"
  else
    bad "validate.yml's test-engines matrix atmos must be [\"$use\", \"$floor\"] (has [${matrix}])"
  fi
  for v in $use $floor; do
    grep -qE "image:[[:space:]]*ghcr\.io/cloudposse/atmos:${v//./\\.}@" "$engines" 2>/dev/null \
      && ok "validate.yml test-engines has an image for Atmos $v" \
      || bad "validate.yml's test-engines matrix needs an include with image ghcr.io/cloudposse/atmos:${v}@sha256:<digest>"
  done
  # Smoke inherits the pinned use image from setup-atmos. Its only
  # override must be the same floor we exercise in validation.
  smoke=.github/workflows/smoke.yml
  if grep -Fxq '        track: [use, floor]' "$smoke" &&
     grep -Fxq "            atmos: \"$floor\"" "$smoke" &&
     grep -Fq "image: ghcr.io/cloudposse/atmos:$floor@sha256:" "$smoke"; then
    ok "smoke.yml uses the default and Atmos floor $floor"
  else
    bad "smoke.yml must run use and floor with the pinned floor image"
  fi
  for file in "$engines" "$smoke"; do
    grep -Fxq '        engine: [terraform, opentofu]' "$file" || bad "$file must test both engines"
  done
fi

# 5. Custom commands (.atmos.d/*.yaml): every dependencies.tools pin equals
#    .tool-versions (an Atmos command gets the same CLI as the shell).
for f in .atmos.d/*.yaml; do
  [[ -f "$f" ]] || continue
  while read -r t v; do
    want=$(tool "$t")
    if [[ -z "$want" ]]; then
      bad "$f: dependencies.tools pins $t, which .tool-versions doesn't"
    elif [[ "$v" != "$want" ]]; then
      bad "$f: dependencies.tools pins $t $v but .tool-versions has $want"
    fi
  done < <(awk '
    /^[[:space:]]*dependencies:[[:space:]]*$/ { match($0, /^ */); dep=RLENGTH; intools=0; next }
    dep >= 0 && /^[[:space:]]*tools:[[:space:]]*$/ { match($0, /^ */); tind=RLENGTH; intools=1; next }
    intools {
      match($0, /^ */)
      if ($0 ~ /^[[:space:]]*$/) next
      if (RLENGTH <= tind) { intools=0; dep=-1; next }
      line=$0; gsub(/[" ]/, "", line); split(line, kv, ":"); print kv[1], kv[2]
    }
  ' dep=-1 "$f")
done
[[ -d .atmos.d ]] && ok ".atmos.d commands pin tools as .tool-versions does"

if [[ $fail -ne 0 ]]; then
  echo "Version policy lint FAILED"
  exit 1
fi
echo "Version policy lint passed"
