#!/usr/bin/env bash
# Offline regression tests for the privilege boundary and failure cases (D7).
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export TEST_DIR=$tmp
script=./scripts/eks-isolated.sh
overlay=ci/eks-isolated.yaml

# Verify Atmos resolves the two variants of the same stack independently.
container() {
  atmos describe stacks -s ci-use1-floci --components aws --format=json |
    jq -e '."ci-use1-floci".components.emulator.aws.container'
}
container | jq -e '.env.FLOCI_SERVICES_EKS_MOCK == "true" and (.mounts // []) == []'
ATMOS_STACKS_INCLUDED_PATHS=$overlay atmos validate stacks
pins=stacks/ci/eks-images.txt
minor=$(awk '$1 == "kubernetes_version:" {gsub(/"/,"",$2); print $2}' stacks/catalog/k8s/baseline.yaml)
ATMOS_STACKS_INCLUDED_PATHS=$overlay container | jq -e --arg minor "$minor" --rawfile pins "$pins" '
  ($pins | split("\n") | map(split("@")[0])) as $tags |
  (.env.FLOCI_SERVICES_EKS_IMAGE_TEMPLATE | sub("%s"; $minor)) as $node |
  (.env.FLOCI_SERVICES_EKS_BLOCK_STORAGE_PROVISIONER_IMAGE) as $provisioner |
  ($node | startswith("rancher/k3s:v"+$minor+".")) and
  ($provisioner | startswith("rancher/local-path-provisioner:")) and
  ($tags | index($node) != null and index($provisioner) != null) and
  .env.FLOCI_SERVICES_EKS_MOCK == "false" and
  .mounts == [{type:"bind", source:"/var/run/docker.sock", target:"/var/run/docker.sock"}]'
awk -F '[:@]' 'seen[$1]++ {exit 1} END {if (NR < 2) exit 1}' stacks/ci/eks-images.txt

# Stub both privileged commands before simulating the hosted environment.
cat >"$tmp/sudo" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$TEST_DIR/firewall"
if [[ $* == *" -L "* ]]; then
  p=0 r=0
  if [[ -e $TEST_DIR/sent ]]; then
    [[ $CASE == unrelated ]] || p=1
    [[ $CASE == missing-reject ]] || r=1
  fi
  echo "$p 60 tcp -- * * 0.0.0.0/0 1.1.1.1 tcp dpt:80"
  echo "$r 60 REJECT all -- * * 0.0.0.0/0 0.0.0.0/0 reject-with icmp-port-unreachable"
fi
STUB
cat >"$tmp/docker" <<'STUB'
#!/usr/bin/env bash
set -eu
echo "$*" >>"$TEST_DIR/docker.log"
case "$*" in
  "save --platform linux/amd64 -o "*)
    touch "$TEST_DIR/images.tar"
    shift 5
    printf 'docker.io/%s\n' "$@" >"$TEST_DIR/preload" ;;
  *" ctr -n k8s.io images import --local --platform linux/amd64 -")
    [[ $CASE != import-failure ]] || exit 1
    touch "$TEST_DIR/imported" ;;
  *" ctr -n k8s.io images list -q")
    [[ -e $TEST_DIR/imported ]] || exit 1
    if [[ $CASE == missing-image ]]; then
      tail -n +2 "$TEST_DIR/preload"
    else
      cat "$TEST_DIR/preload"
    fi ;;
  "ps -q "*) echo abcdef123456 ;;
  "ps --filter "*) echo floci ;;
  *" run isolation-probe "*)
    for arg in "$@"; do
      if [[ $arg == --overrides=* ]]; then
        printf '%s\n' "${arg#--overrides=}" >"$TEST_DIR/overrides"
      fi
    done ;;
  *" exec isolation-probe -- wget "*) [[ $CASE != private-failure ]] && echo '{"ready":true}' ;;
  *" exec isolation-probe -- sh "*)
    [[ $CASE != exec-failure ]] || exit 1
    touch "$TEST_DIR/sent"
    while [[ $1 != sh ]]; do shift; done
    exec "$@" ;;
esac
STUB
cat >"$tmp/wget" <<'STUB'
#!/usr/bin/env bash
[[ $CASE == public-success ]]
STUB
# Use the existing fixture for state and the chart transform for rendering.
export REAL_ATMOS=$(command -v atmos)
atmos describe component k8s/eks-auto-mode -s ci-use1-test --format=json >"$tmp/fixture"
cat >"$tmp/atmos" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "helmfile template "*) jq .vars "$TEST_DIR/fixture" |
    jq -c -f components/helmfile/k8s/eks-auto-mode/objects.jq | jq -c '.[]' ;;
  "describe component k8s/eks-auto-mode "*) cat "$TEST_DIR/fixture" ;;
  *) exec "$REAL_ATMOS" "$@" ;;
esac
STUB
chmod +x "$tmp"/{docker,sudo,wget,atmos}
export PATH="$tmp:$PATH" ATMOS_STACKS_INCLUDED_PATHS=$overlay
export GITHUB_ACTIONS=true RUNNER_OS=Linux RUNNER_ENVIRONMENT=github-hosted
export OPA="$(command -v opa)"
if RUNNER_ENVIRONMENT=self-hosted "$script" prepare "$tmp" 2>/dev/null; then
  echo "self-hosted runner accepted" >&2; exit 1
fi
[[ ! -e $tmp/docker.log && ! -e $tmp/firewall ]]
"$script" prepare "$tmp"
grep -Fxq -- '-n iptables -w -I DOCKER-USER 1 -j CATALOG-EKS' "$tmp/firewall"
grep -Fxq -- '-n iptables -w -A CATALOG-EKS -j REJECT' "$tmp/firewall"
grep -Fxq -- '-n ip6tables -w -I FORWARD 1 -j REJECT' "$tmp/firewall"
CASE=blocked "$script" probe "$tmp"
jq -e '.spec.tolerations == [{key:"node-role.kubernetes.io/control-plane",operator:"Exists",effect:"NoSchedule"}]' "$tmp/overrides"
metrics=$(grep '^rancher/mirrored-metrics-server:' "$pins")
grep -Fq "set image deployment/metrics-server metrics-server=${metrics%@*}" "$tmp/docker.log"
while read -r pin; do
  grep -Fxq "pull $pin" "$tmp/docker.log"
  grep -Fxq "tag $pin ${pin%@*}" "$tmp/docker.log"
  if [[ $pin != rancher/k3s:* ]]; then
    grep '^save ' "$tmp/docker.log" | grep -Fqw -- "${pin%@*}"
  fi
done <"$pins"
grep -q 'kubectl apply --dry-run=server' "$tmp/docker.log"
for scenario in import-failure missing-image private-failure public-success exec-failure unrelated missing-reject; do
  rm -f "$tmp/sent" "$tmp/imported"
  if CASE=$scenario "$script" probe "$tmp" >"$tmp/log" 2>&1; then
    echo "probe accepted $scenario" >&2; exit 1
  fi
done
echo "EKS isolation tests passed"
