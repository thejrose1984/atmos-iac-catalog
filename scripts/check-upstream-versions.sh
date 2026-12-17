#!/usr/bin/env bash
# Drift detection for everything the catalog pins (ADR 0001, D5). Dependabot
# covers GitHub Actions and catalog-owned provider floors; this covers what it
# can't see:
#
#   1. legacy components, for information only: each
#      components/terraform/*/component.yaml's `version:` next to the newest
#      tag of the repo in its `uri:`. Their tags are frozen (D2), so a newer
#      one is never counted as drift;
#   2. tools: every exact pin in .tool-versions (the engines and every CLI)
#      against the newest stable release of its upstream repo;
#   3. Atmos: the image CI installs (the setup-atmos action's default) against
#      Atmos's newest release;
#   3b. emulator images: each image:tag in stacks/catalog/emulator/ against the
#      newest X.Y.Z tag on Docker Hub (Dependabot can't see Atmos emulator
#      components);
#   4. providers: each catalog constraint (`~> MAJOR.MINOR`, in the legacy
#      version policy and catalog-owned versions.tf) against the provider's newest
#      release in the Terraform registry: a newer minor means the floor is
#      behind.
#
# Read-only and auth-free (git ls-remote on public repos, the public Terraform
# registry and Docker Hub APIs). Exits non-zero if anything but a legacy
# component is behind, so the scheduled run opens an issue instead of hiding
# drift.
set -euo pipefail

behind=0

# latest_tag REPO_URL [PREFIX]: newest X.Y.Z tag (pre-releases excluded), as
# tagged, with PREFIX (a tag scheme like jq's `jq-1.8.2`) removed.
latest_tag() {
  git ls-remote --tags --refs "$1" 2>/dev/null \
    | awk -F/ '{print $NF}' \
    | sed "s/^${2:-}//" \
    | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' \
    | sort -V | tail -1
}

# row NAME PINNED LATEST: compare ignoring a leading v, print, count.
row() {
  local status
  if [[ -z "$3" ]]; then
    status="? could not resolve"
  elif [[ "${2#v}" == "${3#v}" ]]; then
    status="up to date"
  else
    status="BEHIND"
    behind=$((behind + 1))
  fi
  printf '%-24s %-12s %-12s %s\n' "$1" "$2" "${3:-?}" "$status"
}

# GitHub repo for a .tool-versions name (the Aqua package's source repo; the
# aliases are in atmos.yaml's toolchain.aliases).
tool_repo() {
  case "$1" in
    terraform) echo hashicorp/terraform ;;
    opentofu) echo opentofu/opentofu ;;
    tflint) echo terraform-linters/tflint ;;
    opa) echo open-policy-agent/opa ;;
    trivy) echo aquasecurity/trivy ;;
    kubectl) echo kubernetes/kubernetes ;;
    helm) echo helm/helm ;;
    helmfile) echo helmfile/helmfile ;;
    velero) echo velero-io/velero ;;
    promtool) echo prometheus/prometheus ;;
    gator) echo open-policy-agent/gatekeeper ;;
    cosign) echo sigstore/cosign ;;
    notation) echo notaryproject/notation ;;
    jq) echo jqlang/jq ;;
    *) echo "" ;;
  esac
}

echo "== Legacy components (tags frozen, ADR 0001 D2; not counted as drift)"
printf '%-24s %-12s %-12s %s\n' "COMPONENT" "PINNED" "LATEST" "STATUS"
printf '%-24s %-12s %-12s %s\n' "------------------------" "------------" "------------" "------"

for cy in components/terraform/*/component.yaml; do
  name=$(basename "$(dirname "$cy")")
  pinned=$(grep -E '^[[:space:]]+version:' "$cy" | head -1 | sed -E 's/.*version:[[:space:]]*"?([^"]+)"?.*/\1/')
  uri=$(grep -E '^[[:space:]]+uri:' "$cy" | head -1 | sed -E 's#.*uri:[[:space:]]*"([^"]+)".*#\1#')
  # Strip everything from `.git` on → github.com/owner/repo, then make it cloneable.
  base=$(echo "$uri" | sed -E 's#\.git.*##')
  repo="https://${base}.git"

  latest=$(latest_tag "$repo") || latest=""
  printf '%-24s %-12s %-12s %s\n' "$name" "$pinned" "${latest:-?}" "frozen"
done

echo
echo "== Tools (.tool-versions)"
while read -r tool pinned _; do
  [[ -z "$tool" || "$tool" == \#* ]] && continue
  repo=$(tool_repo "$tool")
  if [[ -z "$repo" ]]; then
    printf '%-24s %-12s %-12s %s\n' "$tool" "$pinned" "?" "? no upstream repo mapped in $0"
    behind=$((behind + 1))
    continue
  fi
  prefix=""; [[ "$tool" == jq ]] && prefix="jq-"   # jq tags releases jq-X.Y.Z
  row "$tool" "$pinned" "$(latest_tag "https://github.com/$repo.git" "$prefix")"
done <.tool-versions

echo
echo "== Atmos"
# CI's Atmos: the setup-atmos action's default image (atmos.yaml's `use`).
atmos_pins=$(grep -hoE 'ghcr\.io/cloudposse/atmos:[0-9]+\.[0-9]+\.[0-9]+@' .github/actions/setup-atmos/action.yml | sed -E 's/.*:([^@]+)@/\1/' | sort -u)
atmos_latest=$(latest_tag https://github.com/cloudposse/atmos.git)
for p in $atmos_pins; do row "atmos (CI image)" "$p" "$atmos_latest"; done

echo
echo "== Emulator images (stacks/catalog/emulator)"
for ref in $(sed -nE 's/^[[:space:]]*image:[[:space:]]*"?([^"@[:space:]]+).*/\1/p' stacks/catalog/emulator/*.yaml); do
  repo=${ref%:*}; tag=${ref##*:}
  [[ "$repo" == */* ]] || repo="library/$repo"
  latest=$(curl -fsS "https://hub.docker.com/v2/repositories/$repo/tags?page_size=100" 2>/dev/null \
    | jq -r '.results[].name' 2>/dev/null | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
  row "${repo#library/}" "$tag" "$latest"
done

echo
echo "== Providers (constraint floor vs newest release)"
for f in stacks/catalog/versions/legacy.yaml $(ls components/terraform/{aws,azure,gcp,test}/*/versions.tf 2>/dev/null); do
  # `source = "hashicorp/x"` followed by `version = "~> M.N"` in each block.
  awk '/source[[:space:]]*=/{gsub(/[" ]/,"",$0); split($0,a,"="); src=a[2]}
       /version[[:space:]]*=/ && src!=""{gsub(/[" ]/,"",$0); split($0,a,"="); print src, a[2]; src=""}' "$f"
done | sort -u | while read -r src constraint; do
  ns=${src%/*}; ty=${src#*/}
  latest=$(curl -fsS "https://registry.terraform.io/v1/providers/$ns/$ty" 2>/dev/null | sed -nE 's/.*"version":"([0-9]+\.[0-9]+)\.[0-9]+".*/\1/p' | head -1)
  floor=${constraint#\~>}
  row "$src" "$constraint" "${latest:+~>$latest}"
  [[ "${floor}" == "${latest}" ]] || echo "BEHIND" >>"${TMPDIR:-/tmp}/drift.$$"
done
if [[ -f "${TMPDIR:-/tmp}/drift.$$" ]]; then
  behind=$((behind + $(wc -l <"${TMPDIR:-/tmp}/drift.$$")))
  rm -f "${TMPDIR:-/tmp}/drift.$$"
fi

echo
if [[ $behind -ne 0 ]]; then
  echo "Drift: $behind pin(s) behind. Tools and Atmos: bump the pin (and every place check-versions.sh names) in its own PR. Emulator images: bump the tag and digest in stacks/catalog/emulator/ in its own PR. Providers: raise the floor in stacks/catalog/versions/legacy.yaml and every catalog-owned versions.tf together (docs/versions.md)."
  exit 1
fi
echo "All watched pins are current."
