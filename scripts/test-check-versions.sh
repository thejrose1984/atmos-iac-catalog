#!/usr/bin/env bash
# Tests for check-versions.sh: builds small repo trees in a temp directory,
# runs the lint in each, and checks it passes or fails as expected. Offline.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
lint="$here/check-versions.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
failures=0

# A minimal tree that passes: pins, overlays, one legacy and one owned component.
base() {
  local t=$1
  mkdir -p "$t/overlays" "$t/components/terraform/legacy" "$t/stacks/deploy"
  printf 'terraform 1.17.3\nopentofu 1.13.11\n' >"$t/.tool-versions"
  cat >"$t/overlays/catalog-versions.tf" <<'EOF'
terraform {
  required_version = "~> 1.17.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}
EOF
  printf 'terraform {\n  required_version = "~> 1.13.0"\n}\n' >"$t/overlays/opentofu.tofu"
  echo 'apiVersion: atmos/v1' >"$t/components/terraform/legacy/component.yaml"
  cat >"$t/stacks/deploy/s.yaml" <<'EOF'
dependencies:
  tools:
    terraform: "1.17.3"
    opentofu: "1.13.11"
EOF
  owned "$t" aws/network "~> 6.75"
  git -C "$t" init -q
}

# owned <tree> <cloud/name> <aws constraint>
owned() {
  local d="$1/components/terraform/$2"
  mkdir -p "$d"
  cat >"$d/versions.tf" <<EOF
terraform {
  required_version = "~> 1.17.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "$3"
    }
  }
}
EOF
  printf '# OpenTofu pin\nterraform {\n  required_version = "~> 1.13.0"\n}\n' >"$d/opentofu.tofu"
  echo 'resource "terraform_data" "x" {}' >"$d/main.tf"
}

# expect <pass|fail> <name> <setup commands...>
expect() {
  local want=$1 name=$2; shift 2
  local t="$root/$name"
  base "$t"
  ( cd "$t" && eval "$*" )
  if ( cd "$t" && bash "$lint" >"$t.log" 2>&1 ); then got=pass; else got=fail; fi
  if [[ "$got" == "$want" ]]; then
    reason=$(grep -m1 -- '- FAIL' "$t.log" | sed 's/.*- FAIL //' || true)
    echo "ok   $name ($want)${reason:+: $reason}"
  else
    echo "FAIL $name: wanted $want, got $got"; sed 's/^/     /' "$t.log"; failures=$((failures + 1))
  fi
}

expect pass baseline              ':'
expect pass second-component      'owned . azure/network "~> 6.75"'
expect fail tf-pin-not-exact      'printf "terraform 1.17\nopentofu 1.13.11\n" > .tool-versions'
expect fail overlay-wrong-minor   'sed -i.bak "s/~> 1.17.0/~> 1.14.0/" overlays/catalog-versions.tf'
expect fail tofu-overlay-missing  'rm overlays/opentofu.tofu'
expect fail legacy-no-manifest    'rm components/terraform/legacy/component.yaml'
expect fail stack-wrong-engine    'sed -i.bak "s/1.13.11/1.12.3/" stacks/deploy/s.yaml'
expect fail owned-no-versions     'rm components/terraform/aws/network/versions.tf'
expect fail owned-no-tofu         'rm components/terraform/aws/network/opentofu.tofu'
expect fail owned-wrong-tf-minor  'sed -i.bak "s/~> 1.17.0/~> 1.16.0/" components/terraform/aws/network/versions.tf'
expect fail owned-wrong-tofu-pin  'sed -i.bak "s/~> 1.13.0/~> 1.12.0/" components/terraform/aws/network/opentofu.tofu'
expect fail tofu-has-providers    'printf "terraform {\n  required_version = \"~> 1.13.0\"\n  required_providers {}\n}\n" > components/terraform/aws/network/opentofu.tofu'
expect fail extra-tofu-file       'echo "" > components/terraform/aws/network/versions.tofu'
expect fail providers-twice       'printf "terraform {\n  required_providers {}\n}\n" > components/terraform/aws/network/extra.tf'
expect fail constraint-not-pessimistic 'owned . gcp/network ">= 6.75"'
expect fail constraint-differs    'owned . azure/network "~> 6.70"'
expect fail owned-differs-overlay 'sed -i.bak "s/~> 6.75/~> 6.80/" components/terraform/aws/network/versions.tf'
expect fail lock-file-committed   'touch components/terraform/aws/network/.terraform.lock.hcl && git add -f components/terraform/aws/network/.terraform.lock.hcl'

rm -f components/terraform/*/*/*.bak 2>/dev/null || true
if [[ $failures -ne 0 ]]; then echo "$failures test(s) failed"; exit 1; fi
echo "All check-versions.sh tests passed"
