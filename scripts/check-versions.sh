#!/usr/bin/env bash
# Deterministic version-policy lint (no network / no reference-architecture
# needed). Asserts the catalog enforces Terraform 1.14.x and AWS provider v5.
set -euo pipefail

fail=0
note() { echo "  - $1"; }

echo "== Version policy lint =="

# 1. Toolchain (.tool-versions) pins Terraform 1.14.x and pins OpenTofu
if [[ -f .tool-versions ]] && grep -Eq '^terraform 1\.14\.[0-9]+$' .tool-versions; then
  note "OK   .tool-versions pins Terraform 1.14.x ($(grep '^terraform ' .tool-versions))"
else
  note "FAIL .tool-versions must pin 'terraform 1.14.x'"; fail=1
fi
if [[ -f .tool-versions ]] && grep -Eq '^opentofu [0-9]+\.[0-9]+\.[0-9]+$' .tool-versions; then
  note "OK   .tool-versions pins OpenTofu ($(grep '^opentofu ' .tool-versions))"
else
  note "FAIL .tool-versions must pin 'opentofu <x.y.z>'"; fail=1
fi

# 2. Overlay declares the required bounds
overlay=overlays/catalog-versions.tf
if grep -Eq 'version[[:space:]]*=[[:space:]]*"~>[[:space:]]*5\.0"' "$overlay"; then
  note "OK   overlay caps AWS provider at ~> 5.0 (excludes 6.x)"
else
  note "FAIL overlay must constrain aws to ~> 5.0"; fail=1
fi
if grep -Eq 'required_version[[:space:]]*=[[:space:]]*"~>[[:space:]]*1\.14' "$overlay"; then
  note "OK   overlay requires Terraform ~> 1.14"
else
  note "FAIL overlay must set required_version ~> 1.14"; fail=1
fi

# 3. Every component declares a pinned, vendored source (component.yaml)
shopt -s nullglob
for d in components/terraform/*/; do
  if [[ -f "$d/component.yaml" ]]; then
    note "OK   ${d} has component.yaml (pinned source)"
  else
    note "FAIL ${d} missing component.yaml (pinned source)"; fail=1
  fi
done

# 4. Deploy stacks declare the toolchain dependency on Terraform 1.14.x so the
#    managed toolchain auto-installs the engine (must match .tool-versions).
for s in stacks/deploy/*.yaml; do
  if grep -Eq '^[[:space:]]+terraform: "1\.14\.[0-9]+"' "$s"; then
    note "OK   ${s} declares Terraform 1.14.x in dependencies.tools"
  else
    note "FAIL ${s} must declare 'terraform: \"1.14.x\"' under dependencies.tools"; fail=1
  fi
done

if [[ $fail -ne 0 ]]; then
  echo "Version policy lint FAILED"
  exit 1
fi
echo "Version policy lint passed"
