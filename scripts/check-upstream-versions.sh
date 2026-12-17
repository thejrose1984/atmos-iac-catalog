#!/usr/bin/env bash
# Drift detection for the pinned upstream component versions.
#
# This catalog's core job is curating versions, yet the AWS-provider constraint
# floats (`~> MAJOR.MINOR`) while the upstream COMPONENT pins are exact tags with no automation
# watching them (Dependabot's terraform ecosystem is intentionally off). So the
# pins can rot silently. For each components/terraform/*/component.yaml this reads
# the pinned `version:` and the upstream repo from `uri:`, queries the repo's
# tags, and reports whether a newer tag exists.
#
# Read-only and auth-free (git ls-remote on public repos). Exits non-zero if any
# component is behind, so a scheduled CI run surfaces drift instead of hiding it.
set -euo pipefail

behind=0
rows=""
printf '%-24s %-12s %-12s %s\n' "COMPONENT" "PINNED" "LATEST" "STATUS"
printf '%-24s %-12s %-12s %s\n' "------------------------" "------------" "------------" "------"

for cy in components/terraform/*/component.yaml; do
  name=$(basename "$(dirname "$cy")")
  pinned=$(grep -E '^[[:space:]]+version:' "$cy" | head -1 | sed -E 's/.*version:[[:space:]]*"?([^"]+)"?.*/\1/')
  uri=$(grep -E '^[[:space:]]+uri:' "$cy" | head -1 | sed -E 's#.*uri:[[:space:]]*"([^"]+)".*#\1#')
  # Strip everything from `.git` on → github.com/owner/repo, then make it cloneable.
  base=$(echo "$uri" | sed -E 's#\.git.*##')
  repo="https://${base}.git"

  latest=$(git ls-remote --tags --refs "$repo" 2>/dev/null \
    | awk -F/ '{print $NF}' \
    | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' \
    | sort -V | tail -1)

  if [[ -z "$latest" ]]; then
    status="? could not resolve tags"
  elif [[ "$pinned" == "$latest" ]]; then
    status="up to date"
  else
    status="BEHIND"
    behind=$((behind + 1))
  fi
  printf '%-24s %-12s %-12s %s\n' "$name" "$pinned" "${latest:-?}" "$status"
done

echo
if [[ $behind -ne 0 ]]; then
  echo "Upstream drift: $behind component(s) behind latest. Review and bump the pin in the component.yaml (and re-run \`make govcheck\` after)."
  exit 1
fi
echo "All upstream component pins are current."
