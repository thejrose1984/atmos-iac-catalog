#!/usr/bin/env bash
# D7. The VM is the isolation boundary. Keep the firewall in place until
# GitHub discards it, including if an apply or emulator teardown fails.
set -Eeuo pipefail
# Keep the failing line visible in check annotations even without the job log.
trap 'echo "::error file=scripts/eks-isolated.sh,line=$LINENO::EKS isolation failed at line $LINENO" >&2' ERR

fail() { echo "::error::EKS isolation: $*" >&2; exit 1; }
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted &&
   ${RUNNER_OS:-} == Linux && ${ATMOS_STACKS_INCLUDED_PATHS:-} == ci/eks-isolated.yaml ]] ||
  fail "requires the isolated stack on a disposable GitHub-hosted Linux runner"

tmp=${2:?missing smoke directory}
archive=$tmp/images.tar
images=stacks/ci/eks-images.txt
chain=CATALOG-EKS
firewall() { sudo -n iptables -w "$@"; }

prepare() {
  ./scripts/policy.sh exceptions
  # Verify the socket exception is still present before granting access.
  opa eval --fail --data compliance/exceptions.yaml \
    'data.exceptions[_].id == "floci-eks-isolated-docker-socket"' >/dev/null
  local floci ref tag
  local -a preload=()
  floci=$(atmos describe stacks -s ci-use1-floci --components aws --format=json |
    jq -er '."ci-use1-floci".components.emulator.aws.container.image')
  [[ $floci =~ @sha256:[a-f0-9]{64}$ ]] || fail "unpinned Floci"
  docker pull "$floci"
  # Floci selects a k3s tag from the EKS minor. k3s manifests also use
  # tags. Give each tag only the content pulled by its reviewed digest.
  while read -r ref; do
    [[ $ref =~ ^rancher/[a-z0-9-]+:[a-zA-Z0-9.-]+@sha256:[a-f0-9]{64}$ ]] ||
      fail "bad image pin: $ref"
    tag=${ref%@*}
    docker pull "$ref"
    docker tag "$ref" "$tag"
    if [[ $tag != rancher/k3s:* ]]; then preload+=("$tag"); fi
  done <"$images"
  # Export only the hosted runner's platform. A multi-platform OCI index
  # can reference manifests that the local Docker store never downloaded.
  docker save --platform linux/amd64 -o "$archive" "${preload[@]}"

  # All forwarded traffic on this job belongs to the test. This covers
  # Docker's default bridge and any VPC bridges Floci creates later.
  firewall -C FORWARD -j DOCKER-USER
  firewall -N "$chain"
  for cidr in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16; do
    firewall -A "$chain" -d "$cidr" -j RETURN
  done
  # A counter only (no target) distinguishes the probe from background
  # retries. It falls through to the same reject as every other address.
  firewall -A "$chain" -p tcp -d 1.1.1.1/32 --dport 80
  firewall -A "$chain" -j REJECT
  firewall -I DOCKER-USER 1 -j "$chain"
  sudo -n ip6tables -w -I FORWARD 1 -j REJECT
}

rejected() {
  firewall -L "$chain" -nvx | awk '
    / 1[.]1[.]1[.]1 .*dpt:80/ {probe=$1}
    $3 == "REJECT" {reject=$1}
    END {if (probe == "" || reject == "") exit 1; print probe, reject}'
}

# Use only the pinned node's bundled kubectl and kubeconfig. Never consult
# the runner's current context, or expose the k3s credentials to the runner.
kube() {
  docker exec "$node" kubectl --request-timeout=150s "$@" ||
    fail "kubectl failed at script line ${BASH_LINENO[0]}"
}

import_images() {
  local ref tag available
  # Use ctr's local importer with the matching platform. Keep unpacking
  # enabled. Verify all tags in the same namespace the kubelet uses.
  if ! docker exec -i "$node" ctr -n k8s.io images import --local --platform linux/amd64 - \
      <"$archive" 2>"$tmp/import.log"; then
    cat "$tmp/import.log" >&2
    fail "containerd import failed: $(tail -c 480 "$tmp/import.log" | tr -cd '[:alnum:] ._:/=-')"
  fi
  available=$(docker exec "$node" ctr -n k8s.io images list -q)
  while read -r ref; do
    tag=${ref%@*}
    [[ $tag == rancher/k3s:* ]] && continue
    grep -Fxq "docker.io/$tag" <<<"$available" || fail "missing preloaded image $tag"
  done <"$images"
}

probe() {
  local k3s node busybox metrics before after floci old_probe old_reject new_probe new_reject
  k3s=$(grep '^rancher/k3s:' "$images")
  busybox=$(grep '^rancher/mirrored-library-busybox:' "$images")
  metrics=$(grep '^rancher/mirrored-metrics-server:' "$images")
  node=$(docker ps -q --filter "ancestor=$k3s")
  [[ $node =~ ^[a-f0-9]+$ ]] || fail "expected one running node from $k3s"
  import_images
  kube wait --for=condition=Ready node --all --timeout=120s
  # k3s 1.36.8 ships a manifest for v0.9.1. Keep its deployment and
  # select the preloaded patch explicitly, without relabeling the image.
  kube -n kube-system set image deployment/metrics-server "metrics-server=${metrics%@*}"
  kube -n kube-system rollout status deployment/coredns --timeout=120s
  kube -n kube-system rollout status deployment/metrics-server --timeout=120s
  kube -n kube-system get pods -o wide

  # Require a working pod and a successful private HTTP request first.
  floci=$(docker ps --filter label=tools.atmos.instance=ci-use1-floci/emulator/aws --format '{{.Names}}')
  [[ $floci =~ ^[a-zA-Z0-9_.-]+$ ]] || fail "expected one Floci container"
  # Auto Mode taints the control plane before any NodePool exists. Only
  # this test pod needs to run there. Leave the node's taints intact.
  kube run isolation-probe --restart=Never --image="${busybox%@*}" --image-pull-policy=Never \
    --overrides='{"spec":{"tolerations":[{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"}]}}' \
    --command -- sleep 300
  kube wait --for=condition=Ready pod/isolation-probe --timeout=120s
  kube exec isolation-probe -- wget -T 5 -qO- "http://$floci:4566/_floci/init" | jq -e '.ready == true'

  # Check the failure *inside* the pod. A broken exec, missing binary or
  # unreachable internet upstream of the runner cannot satisfy both checks.
  before=$(rejected)
  kube exec isolation-probe -- sh -ec '
    if wget -T 5 -O /dev/null http://1.1.1.1/; then
      echo "Public egress succeeded" >&2
      exit 1
    fi'
  after=$(rejected)
  read -r old_probe old_reject <<<"$before"
  read -r new_probe new_reject <<<"$after"
  (( new_probe > old_probe && new_reject > old_reject )) || fail "no new rejection at the runner firewall"
  echo "Pod reached Floci and the runner rejected public egress."

  # Exercise the actual EKS state and Floci's Auto Mode CRDs without
  # provisioning additional, unseeded nodes. Check the exact rendered file.
  kube wait --for=condition=Established crd/nodeclasses.eks.amazonaws.com crd/nodepools.karpenter.sh --timeout=60s
  atmos helmfile template k8s/eks-auto-mode -s ci-use1-floci \
    --global-options '--selector name=eks-auto-mode' >"$tmp/compute.yaml"
  ./scripts/policy.sh eks-storage ci-use1-floci <"$tmp/compute.yaml"
  docker exec -i "$node" kubectl apply --dry-run=server -f - <"$tmp/compute.yaml"
}

case ${1:-} in
  prepare) prepare ;;
  probe) probe ;;
  *) fail "expected prepare or probe" ;;
esac
