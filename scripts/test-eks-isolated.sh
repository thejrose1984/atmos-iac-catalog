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
  "buildx imagetools inspect --raw "*)
    if [[ $5 == *@$CHILD ]]; then
      cat "$TEST_DIR/child"
    else
      cat "$TEST_DIR/index"
      if [[ ${CASE:-} == corrupt-index ]]; then echo changed; fi
    fi ;;
  *" ctr -n k8s.io images import --local --platform linux/amd64 -")
    [[ $CASE != import-failure ]] || exit 1
    tar -xOf - index.json | jq -er '.manifests[].annotations["io.containerd.image.name"]' >>"$TEST_DIR/preload"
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
  *" exec isolation-probe -- wget "*)
    [[ $CASE != private-failure ]] || exit 1
    if [[ $CASE == not-ready ]]; then
      echo '{"completed":{"ready":false},"scripts":{"ready":[]},"ready":true}'
    else
      echo '{"completed":{"boot":true,"start":true,"ready":true,"shutdown":false},"scripts":{"ready":[]}}'
    fi ;;
  *" exec isolation-probe -- sh "*)
    [[ $CASE != exec-failure ]] || exit 1
    touch "$TEST_DIR/sent"
    while [[ $1 != sh ]]; do shift; done
    exec "$@" ;;
esac
STUB
cat >"$tmp/curl" <<'STUB'
#!/usr/bin/env bash
set -eu
case "${!#}" in
  https://auth.docker.io/*) echo '{"token":"fixture"}' ;;
  https://registry-1.docker.io/*)
    read -r header
    [[ $header == 'Authorization: Bearer fixture' ]] || exit 1
    case "${!#}" in
      *mirrored-coredns-coredns*/blobs/"$CONFIG") [[ ${CASE:-} != missing-config ]] || exit 22 ;;
      *mirrored-coredns-coredns*/blobs/"$LAYER") if [[ ${CASE:-} == corrupt-layer ]]; then echo changed; exit; fi ;;
    esac
    case "${!#}" in
      */"$CONFIG") cat "$TEST_DIR/config" ;;
      */"$LAYER") cat "$TEST_DIR/layer" ;;
      *) exit 1 ;;
    esac ;;
  *) exit 1 ;;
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
  *) cd "$CATALOG_ROOT"; exec "$REAL_ATMOS" "$@" ;;
esac
STUB
chmod +x "$tmp"/{docker,sudo,wget,atmos,curl}
export PATH="$tmp:$PATH" ATMOS_STACKS_INCLUDED_PATHS=$overlay
export GITHUB_ACTIONS=true RUNNER_OS=Linux RUNNER_ENVIRONMENT=github-hosted
export OPA="$(command -v opa)"
if RUNNER_ENVIRONMENT=self-hosted "$script" prepare "$tmp" 2>/dev/null; then
  echo "self-hosted runner accepted" >&2; exit 1
fi
[[ ! -e $tmp/docker.log && ! -e $tmp/firewall ]]
printf '{"os":"linux","architecture":"amd64"}' >"$tmp/config"
# The fixture index and child have distinct digests, just like the real pins.
digest() { sha256sum "$1" | cut -d' ' -f1; }
printf layer >"$tmp/layer"
export CONFIG=sha256:$(digest "$tmp/config") LAYER=sha256:$(digest "$tmp/layer")
printf '{"config":{"digest":"%s"},"layers":[{"digest":"%s"}]}' "$CONFIG" "$LAYER" >"$tmp/child"
export CHILD=sha256:$(digest "$tmp/child") CATALOG_ROOT=$PWD
printf '{"manifests":[{"platform":{"os":"linux","architecture":"amd64"},"digest":"%s"}]}' "$CHILD" >"$tmp/index"
mkdir -p "$tmp/stacks/ci"
ln -s "$PWD"/{components,scripts,compliance} "$tmp/"
ln -s "$PWD/stacks/schemas" "$tmp/stacks/"
sed "/^rancher\/k3s:/!s/@sha256:.*/@sha256:$(digest "$tmp/index")/" "$pins" >"$tmp/$pins"
cd "$tmp"
for scenario in corrupt-index missing-config corrupt-layer; do
  mkdir "$tmp/$scenario"
  if CASE=$scenario "$script" prepare "$tmp/$scenario" >"$tmp/log" 2>&1; then
    echo "prepare accepted $scenario" >&2; exit 1
  fi
  if [[ $scenario == corrupt-index ]]; then
    grep -q 'manifest digest mismatch' "$tmp/log"
  else
    grep -q 'blob for rancher/mirrored-coredns-coredns' "$tmp/log"
  fi
  [[ ! -e $tmp/firewall ]]
done
"$script" prepare "$tmp"
grep -Fxq -- '-n iptables -w -I DOCKER-USER 1 -j CATALOG-EKS' "$tmp/firewall"
grep -Fxq -- '-n iptables -w -A CATALOG-EKS -j REJECT' "$tmp/firewall"
grep -Fxq -- '-n ip6tables -w -I FORWARD 1 -j REJECT' "$tmp/firewall"
CASE=blocked "$script" probe "$tmp"
jq -e '.spec.tolerations == [{key:"node-role.kubernetes.io/control-plane",operator:"Exists",effect:"NoSchedule"}]' "$tmp/overrides"
metrics=$(grep '^rancher/mirrored-metrics-server:' "$pins")
grep -Fq "set image deployment/metrics-server metrics-server=${metrics%@*}" "$tmp/docker.log"
while read -r pin; do
  tag=${pin%@*}
  if [[ $pin == rancher/k3s:* ]]; then
    grep -Fxq "pull $pin" "$tmp/docker.log"
    grep -Fxq "tag $pin $tag" "$tmp/docker.log"
  else
    grep -Fxq "buildx imagetools inspect --raw $pin" "$tmp/docker.log"
    grep -Fxq "buildx imagetools inspect --raw ${tag%:*}@$CHILD" "$tmp/docker.log"
    archive="$tmp/${tag##*/}.tar"
    tar -xOf "$archive" oci-layout | jq -e '.imageLayoutVersion == "1.0.0"' >/dev/null
    for blob in child config layer; do
      tar -xOf "$archive" "blobs/sha256/$(digest "$tmp/$blob")" | cmp - "$tmp/$blob"
    done
  fi
done <"$pins"
grep -q 'kubectl apply --dry-run=server' "$tmp/docker.log"
for scenario in import-failure missing-image private-failure not-ready public-success exec-failure unrelated missing-reject; do
  rm -f "$tmp/sent" "$tmp/imported" "$tmp/preload"
  if CASE=$scenario "$script" probe "$tmp" >"$tmp/log" 2>&1; then
    echo "probe accepted $scenario" >&2; exit 1
  fi
  if [[ $scenario == private-failure || $scenario == not-ready ]]; then
    [[ ! -e $tmp/sent ]]
  fi
done
echo "EKS isolation tests passed"
