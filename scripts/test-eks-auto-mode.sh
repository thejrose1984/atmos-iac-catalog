#!/usr/bin/env bash
# Test the same state-to-manifest transform Helmfile uses, without a cluster.
set -euo pipefail
component=k8s/eks-auto-mode
filter=components/helmfile/$component/objects.jq
inputs=$(atmos describe component "$component" -s ci-use1-test --format json | jq -ce .vars)
objects=$(jq -ce -f "$filter" <<<"$inputs")

jq -e --argjson inputs "$inputs" '
  length == 4 and
  (.[0] | .kind == "ConfigMap" and .metadata == {name:"amazon-vpc-cni", namespace:"kube-system"}
    and .data["enable-network-policy-controller"] == "true") and
  (.[1] | .kind == "NodeClass" and .metadata.name == "catalog" and
    .spec.role == $inputs.node_role_name and
    .spec.subnetSelectorTerms == ($inputs.subnet_ids | sort | map({id:.})) and
    .spec.securityGroupSelectorTerms == [{id:$inputs.cluster_security_group_id}] and
    .spec.ephemeralStorage.kmsKeyID == $inputs.disk_kms_key_arn and
    .spec.networkPolicy == "DefaultAllow" and .spec.networkPolicyEventLogs == "Enabled") and
  all(.[2:][]; .kind == "NodePool" and .spec.template.spec.nodeClassRef ==
    {group:"eks.amazonaws.com", kind:"NodeClass", name:"catalog"}) and
  .[2].spec.weight > .[3].spec.weight and
  .[2].spec.template.spec.taints == [{key:"CriticalAddonsOnly", effect:"NoSchedule"}] and
  .[3].spec.template.spec.taints == null
' <<<"$objects" >/dev/null

for mutation in '.disk_kms_key_arn=null' '.disk_kms_key_arn="alias/aws/ebs"'   '.node_role_name=""' '.subnet_ids=[]' '.subnet_ids=[null]' '.cluster_security_group_id=null'; do
  if jq "$mutation" <<<"$inputs" | jq -e -f "$filter" >/dev/null 2>&1; then
    echo "Accepted invalid input: $mutation" >&2
    exit 1
  fi
done

# Exercise Atmos, Helmfile and the local chart together in the pinned toolchain.
if [[ ${1:-} == --render ]]; then
  rendered=$(atmos helmfile template "$component" -s ci-use1-test)
  # Check both pipelines before diff so a parser error after valid objects fails lint.
  expected=$(jq -cS '.[]' <<<"$objects" | sort)
  actual=$(grep '^{' <<<"$rendered" | jq -cS . | sort)
  diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$actual")
fi
