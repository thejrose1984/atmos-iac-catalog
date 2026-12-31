#!/usr/bin/env bash
# Findings are advisory. Scanner and JSON errors must still fail the command.
set -euo pipefail

# The Atmos report goes to both the runner log and a Markdown summary.
# Never copy source excerpts, comments or raw parser diagnostics into CI.
# Encode PR-controlled paths to keep workflow commands and Markdown inert.
if ! zizmor --offline --format json --no-exit-codes --collect=all \
  --strict-collection --no-config --no-ignores .github 2>/dev/null |
  jq -ers '
    if length != 1 or (.[0] | type) != "array" then error("invalid zizmor report") else .[0] end |
    "Advisory findings: \(length)",
    (.[] |
      .determinations as $d |
      (first(.locations[] | select(.symbolic.kind == "Primary")) // error("missing primary location")) as $loc |
      ($loc.symbolic.key.Local.verbatim_path | split("/") | map(@uri) | join("/")) as $path |
      "\($d.severity) (\($d.confidence) confidence) \(.ident)  \($path):\($loc.concrete.location.start_point.row + 1)")
  '; then
  echo "Incomplete scan. For diagnostics run zizmor --offline --collect=all --strict-collection --no-config --no-ignores .github locally." >&2
  exit 1
fi
