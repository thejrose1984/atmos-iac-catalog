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
ATMOS_STACKS_INCLUDED_PATHS=$overlay container | jq -e '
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
  "save "*) touch "$TEST_DIR/images.tar" ;;
  "ps -q "*) echo abcdef123456 ;;
  "ps --filter "*) echo floci ;;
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
grep -q 'kubectl apply --dry-run=server' "$tmp/docker.log"
for scenario in private-failure public-success exec-failure unrelated missing-reject; do
  rm -f "$tmp/sent"
  if CASE=$scenario "$script" probe "$tmp" >"$tmp/log" 2>&1; then
    echo "probe accepted $scenario" >&2; exit 1
  fi
done
echo "EKS isolation tests passed"
