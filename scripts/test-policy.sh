#!/usr/bin/env bash
# End-to-end tests of the stack policy (stacks/mixins/, stacks/schemas/opa/):
# builds small stack trees in a temp directory and checks that CI's check
# (policy.sh stacks) and Atmos's own (`atmos validate component`) pass or fail
# as expected. Offline. The rules' unit tests are beside the rules.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
OPA=${OPA:-$(command -v opa || (cd "$repo" && atmos toolchain which opa))}
export OPA
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

tree() {
  local t=$1
  mkdir -p "$t/stacks/deploy" "$t/stacks/catalog" "$t/scripts" "$t/compliance" "$t/components/terraform/aws/eks"
  cp -R "$repo/stacks/mixins" "$repo/stacks/schemas" "$t/stacks/"
  cp -R "$repo/stacks/catalog/k8s" "$t/stacks/catalog/"
  cp "$repo/scripts/policy.sh" "$t/scripts/"
  # Dates far ahead: these tests mustn't start failing as support ends.
  printf 'k8s_support: {aws: {"1.36": "2200-01-01", "1.20": "2022-11-01"}}\n' >"$t/compliance/k8s-support.yaml"
  # No version or toolchain section: every case runs on the calling Atmos.
  cat >"$t/atmos.yaml" <<'YAML'
base_path: "."
components: {terraform: {base_path: components/terraform}}
stacks: {base_path: stacks, included_paths: ["deploy/**/*"], name_pattern: "{stage}"}
schemas: {opa: {base_path: stacks/schemas/opa}}
YAML
  echo '# fixture' >"$t/components/terraform/aws/eks/main.tf"
  cat >"$t/stacks/deploy/s.yaml" <<'YAML'
import:
  - mixins/compliance/soc2
  - mixins/compliance/cis-level1
vars:
  stage: s
terraform:
  backend_type: s3
  backend:
    s3: {bucket: b, key: terraform.tfstate, region: us-east-1, encrypt: true, use_lockfile: true, kms_key_id: "arn:aws:kms:us-east-1:111111111111:key/state"}
components:
  terraform:
    cluster:
      metadata:
        component: aws/eks
      vars:
        kubernetes_version: "1.36"
        secrets_encryption: true
        audit_logs: true
        local_accounts: false
        audit_log_retention_days: 365
        kms_rotation_days: 365
        disk_encryption_cmk: true
        deletion_protection: true
        alert_destination: arn:aws:sns:us-east-1:111111111111:alerts
        threat_detection: guardduty
        audit_log_export: log-archive
        image_signing: {cosign: {keys: [release.pub]}}
        image_scanning: inspector
        zone_count: 3
        backup: {enabled: true}
YAML
}

# expect NAME CI ATMOS TEXT EDIT: after EDIT, CI's check and Atmos's must each
# pass or fail as named, and each failure must mention TEXT.
expect() {
  local name=$1 ci=$2 at=$3 text=$4 edit=$5 t="$root/$1" got out
  tree "$t"; cd "$t"; eval "$edit"
  # Atmos unpacks its manifest schema under TMPDIR, and the cases run at the
  # same time: sharing it, one can read another's half-written file.
  mkdir "$t/tmp"; export TMPDIR="$t/tmp"
  for check in ci at; do
    if [[ $check == ci ]]; then out=$(./scripts/policy.sh stacks 2>&1) && got=pass || got=fail
    else out=$(atmos validate component cluster -s s 2>&1) && got=pass || got=fail; fi
    # Atmos wraps long lines; compare without line breaks.
    if [[ $got != "${!check}" ]] || { [[ $got == fail ]] && ! tr -s '\n ' ' ' <<<"$out" | grep -qF -- "$text"; }; then
      echo "FAIL $name ($check): expected ${!check} with \"$text\", got $got"; sed 's/^/    /' <<<"$out"; return 1
    fi
    if grep -qE 'hunter2|AKIA[A-Z]' <<<"$out"; then echo "FAIL $name ($check): output shows the secret"; return 1; fi
  done
  echo "ok   $name"
}

s=stacks/deploy/s.yaml
aws_key="AKIA""ABCDEFGHIJKLMNOP" # assembled, so no scanner takes it for a real one
pids=()
run() { expect "$@" >"$root/$1.log" 2>&1 & pids+=($!); names+=("$1"); }
names=()

run good pass pass '' ':'
run two-zones fail fail 'zone_count must be' 'sed -i.bak "s/zone_count: 3/zone_count: 2/" $s'
run old-kubernetes fail fail 'days of EKS standard support left' 'sed -i.bak "s/\"1.36\"/\"1.20\"/" $s'
run missing-input fail fail 'threat_detection must name' 'sed -i.bak "/threat_detection/d" $s'
run profile-order fail fail 'zone_count must be' 'sed -i.bak -e "s/zone_count: 3/zone_count: 2/" -e "/compliance\/soc2/d" -e "s|  - mixins/compliance/cis-level1|&\n  - mixins/compliance/soc2|" $s'
run profile-list fail fail 'must be a map' 'printf "settings: {compliance: [soc2]}\n" >>$s; sed -i.bak "/mixins\/compliance/d" $s; sed -i.bak "s|^import:|&\n  - mixins/policy|" $s'
run secret-name fail fail 'vars.db_password holds a secret value' 'sed -i.bak "s/zone_count: 3/&\n        db_password: hunter2/" $s'
run secret-value fail fail 'vars.note contains an AWS access key ID' 'sed -i.bak "s/zone_count: 3/&\n        note: $aws_key/" $s'
run local-state fail fail 'backend_type must be a remote backend' 'sed -i.bak "s/backend_type: s3/backend_type: local/; s/    s3: {/    local: {}\n    s3: {/" $s'
run state-key fail fail 'needs encrypt: true and kms_key_id' 'sed -i.bak "s/, kms_key_id: [^}]*//" $s'
run cis-profile fail fail 'cis-level1: audit_logs must be true' 'sed -i.bak "s/audit_logs: true/audit_logs: false/" $s'
run profile-typo fail fail "soc-2 isn't a profile" 'printf "settings: {compliance: {soc-2: true}}\n" >>$s'
# The shared baseline meets both profiles once the stack names its services.
baseline='/kubernetes_version|secrets_encryption|audit_logs|local_accounts|retention_days|rotation_days|disk_encryption|deletion_protection|zone_count|backup:/d; s|component: aws/eks|&\n        inherits: [k8s-cluster/defaults]|; s|^import:|&\n  - catalog/k8s/baseline|'
run baseline pass pass '' 'sed -i.bak -E "$baseline" $s'
run baseline-alone fail fail 'alert_destination must name' 'sed -i.bak -E "$baseline; /alert_destination/d" $s'
# Atmos obeys `disabled` and a missing import; CI must not.
run disabled fail pass 'missing, changed or disabled' 'printf "settings: {validation: {catalog-policy: {schema_type: opa, schema_path: stack/main.rego, disabled: true}}}\n" >>$s'
run disabled-hides-nothing fail pass 'zone_count must be' 'printf "settings: {validation: {catalog-policy: {schema_type: opa, schema_path: stack/main.rego, disabled: true}}}\n" >>$s; sed -i.bak "s/zone_count: 3/zone_count: 2/" $s'
run not-imported fail pass 'missing, changed or disabled' 'sed -i.bak -e "/^import:/d" -e "/mixins\/compliance/d" $s'

failures=0
for i in "${!pids[@]}"; do
  wait "${pids[$i]}" || failures=$((failures + 1))
  cat "$root/${names[$i]}.log"
done

# policy.sh must stop on what it can't read, and keep the last good document.
t="$root/broken"; mkdir -p "$t/scripts" "$t/docs" "$t/stacks" "$t/compliance/exceptions.d"
cp "$repo/scripts/policy.sh" "$t/scripts/"; cp -R "$repo/stacks/schemas" "$t/stacks/"
cp "$repo"/compliance/*.yaml "$t/compliance/"; echo keep >"$t/docs/compliance.md"; cd "$t"
mkdir compliance/exceptions.d/a.yaml # a directory, so reading it fails even as root
echo 'exceptions: []' >compliance/exceptions.d/b.yaml
if ./scripts/policy.sh exceptions >out.log 2>&1; then echo "FAIL unreadable exceptions file passed"; failures=$((failures + 1))
else echo "ok   unreadable-exceptions-file"; fi
echo 'not rego' >>stacks/schemas/opa/stack/main.rego
if ./scripts/policy.sh matrix --write >out.log 2>&1 || [[ $(cat docs/compliance.md) != keep ]]; then
  echo "FAIL broken rules overwrote docs/compliance.md or passed"; failures=$((failures + 1))
else echo "ok   matrix-keeps-document"; fi

# CIS mappings with the real schema. The items are made up.
t="$root/cis"; tree "$t"; cd "$t"; mkdir -p compliance/cis compliance/cis.d/acme
cp "$repo/compliance/controls.yaml" compliance/; cp "$repo/compliance/cis/schema.json" compliance/cis/
map=compliance/cis.d/acme/aws-0.0.1.yaml
cis() { # cis pass|fail NAME TEXT
  local got; ./scripts/policy.sh cis >out.log 2>&1 && got=pass || got=fail
  if [[ $got == "$1" ]] && grep -qF -- "$3" out.log; then echo "ok   $2"
  else echo "FAIL $2: expected $1 with \"$3\", got $got"; sed 's/^/    /' out.log; failures=$((failures + 1)); fi
}
cis fail cis-needs-mapping 'no valid mapping for aws'
cat >$map <<'YAML'
cloud: aws
benchmark: Made up
version: 0.0.1
level1_items: 4
items:
  - {id: "1.1", summary: made up, status: provider, statement: "https://example.com"}
  - {id: "1.2", summary: made up, status: catalog, control: audit-logging, layer: stack}
  - {id: "1.3", summary: made up, status: adopter, guidance: do it}
  - {id: "1.4", summary: made up, status: not-applicable, reason: no nodes}
YAML
cis pass cis-mapping 'OK   CIS mappings'
good=$(cat $map)
for field in statement control layer guidance reason status summary; do
  sed -E "s/, $field: [^,}]+//" <<<"$good" >$map
  cis fail "cis-without-$field" "$field is required"
done
sed 's/status: adopter/status: maybe/' <<<"$good" >$map; cis fail cis-unknown-status 'status'
sed 's/layer: stack/layer: runtime/' <<<"$good" >$map; cis fail cis-not-enforced-yet 'no runtime rule that runs under cis-level1 enforces audit-logging on aws yet'
sed 's/control: audit-logging/control: key-rotation/' <<<"$good" >$map; cis fail cis-soc2-only 'no stack rule that runs under cis-level1 enforces key-rotation'

[[ $failures -eq 0 ]] || { echo "$failures policy test(s) failed"; exit 1; }
echo "All $((${#pids[@]} + 14)) policy tests passed"
