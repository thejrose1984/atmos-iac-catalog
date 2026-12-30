#!/usr/bin/env bash
# Trivy scans for the catalog (ADR 0001, D10). Used by the scan workflow and
# `atmos catalog scan`.
#
#   scan.sh images   every emulator and isolated EKS image: fail on a
#                    HIGH or CRITICAL CVE that has a fixed version
#   scan.sh config   catalog-owned HCL (components/terraform/{aws,azure,gcp}):
#                    fail on a HIGH or CRITICAL misconfiguration
#
# Accepted findings come only from compliance/exceptions.yaml (ADR 0001, D6):
# for each image, the `kind: vulnerability` entries listing its image:tag are
# turned into a Trivy ignore file, with the entry's expiry.
#
# Trivy and OPA default to the Atmos toolchain's pinned binaries; set
# TRIVY=trivy or OPA=opa to use ones on PATH.
set -euo pipefail

EXCEPTIONS=compliance/exceptions.yaml

trivy() {
  if [[ -n "${TRIVY:-}" ]]; then "$TRIVY" "$@"; else atmos toolchain exec trivy -- "$@"; fi
}

opa() {
  if [[ -n "${OPA:-}" ]]; then "$OPA" "$@"; else atmos toolchain exec opa -- "$@"; fi
}

# ignore_file IMAGE_TAG OUT: write the Trivy ignore file (JSON is valid YAML)
# for one image:tag.
ignore_file() {
  opa eval --format raw --data "$EXCEPTIONS" --stdin-input \
    'json.marshal({"vulnerabilities": [{"id": v, "expired_at": sprintf("%vT00:00:00Z", [e.expires]), "statement": sprintf("%s (owner %s)", [e.id, e.owner])} |
       some e in data.exceptions; e.kind == "vulnerability"; input.image in e.images; some v in e.vulnerabilities]})' \
    <<<"{\"image\": \"$1\"}" >"$2"
}

images() {
  # `image: name:tag@sha256:...` lines; scan by digest, the tag is a label.
  sed -nE 's/^[[:space:]]*image:[[:space:]]*"?([^"[:space:]]+)"?.*/\1/p' stacks/catalog/emulator/*.yaml
  cat stacks/ci/eks-images.txt
}

case "${1:-}" in
  images)
    fail=0
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    for ref in $(images); do
      echo "== $ref"
      ignore_file "${ref%%@*}" "$tmp/ignore.yaml"
      trivy image --quiet --severity HIGH,CRITICAL --ignore-unfixed \
        --ignorefile "$tmp/ignore.yaml" --exit-code 1 --format table "$ref" || fail=1
    done
    exit $fail
    ;;
  config)
    dirs=()
    for d in components/terraform/aws components/terraform/azure components/terraform/gcp; do
      [[ -d "$d" ]] && dirs+=("$d")
    done
    if [[ ${#dirs[@]} -eq 0 ]]; then
      echo "No catalog-owned components yet; nothing to scan."
      exit 0
    fi
    fail=0
    for d in "${dirs[@]}"; do
      echo "== $d"
      trivy config --quiet --severity HIGH,CRITICAL --exit-code 1 "$d" || fail=1
    done
    exit $fail
    ;;
  *)
    echo "usage: $0 images|config" >&2
    exit 2
    ;;
esac
