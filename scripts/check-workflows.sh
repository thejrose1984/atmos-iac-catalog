#!/usr/bin/env bash
# Runs the workflow rule (stacks/schemas/opa/ci/workflows.rego; ADR 0001, D7)
# on every file in .github/workflows/. Offline. Exits non-zero on any
# violation.
#
# Each workflow goes to OPA as {path, content, live_deploy}: the rule parses
# the YAML itself, so path-based exceptions match the real file name.
# live_deploy comes from .github/live-deploy-workflows.yaml, the
# adopter-owned list of a fork's deploy workflows (empty in the catalog).
#
# OPA defaults to the Atmos toolchain's pinned binary; set OPA=opa to use one
# on PATH.
set -euo pipefail

opa() {
  if [[ -n "${OPA:-}" ]]; then "$OPA" "$@"; else atmos toolchain exec opa -- "$@"; fi
}

policy=stacks/schemas/opa/ci
list=.github/live-deploy-workflows.yaml

# The list: `workflows: [path, ...]`. A missing file means none.
live='[]'
if [[ -f "$list" ]]; then
  live=$(jq -n --rawfile c "$list" '$c' |
    opa eval --format raw --stdin-input 'json.marshal(object.get(yaml.unmarshal(input), "workflows", []) )' 2>/dev/null || true)
  [[ -n "$live" && "$live" != "null" ]] || live='[]'
fi

fail=0
shopt -s nullglob
for f in .github/workflows/*.yml .github/workflows/*.yaml; do
  out=$(jq -n --arg p "$f" --rawfile c "$f" --argjson l "$live" \
          '{path: $p, content: $c, live_deploy: $l}' |
        opa eval --format raw --stdin-input -d "$policy" \
          'concat("\n", sort([m | some m in data.ci.workflows.deny]))')
  if [[ -n "$out" ]]; then
    echo "FAIL $f"; sed 's/^/  - /' <<<"$out"; fail=1
  else
    echo "OK   $f"
  fi
done

if [[ $fail -ne 0 ]]; then
  echo "Workflow rule FAILED (ADR 0001, D7; docs/ci-emulators.md)"
  exit 1
fi
echo "Workflow rule passed"
