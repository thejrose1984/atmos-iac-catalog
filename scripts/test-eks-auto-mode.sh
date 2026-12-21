#!/usr/bin/env bash
# Test the same state-to-manifest transform Helmfile uses, without a cluster.
set -euo pipefail
component=k8s/eks-auto-mode
filter=components/helmfile/$component/objects.jq
inputs=$(atmos describe component "$component" -s ci-use1-test --format json | jq -ce .vars)
objects=$(jq -ce -f "$filter" <<<"$inputs")

jq -e --argjson inputs "$inputs" '
  length == 5 and
  (.[0] | .kind == "ConfigMap" and .metadata == {name:"amazon-vpc-cni", namespace:"kube-system"}
    and .data["enable-network-policy-controller"] == "true") and
  (.[1] | .kind == "NodeClass" and .metadata.name == "catalog" and
    .spec.role == $inputs.node_role_name and
    .spec.subnetSelectorTerms == ($inputs.subnet_ids | sort | map({id:.})) and
    .spec.securityGroupSelectorTerms == [{id:$inputs.cluster_security_group_id}] and
    .spec.ephemeralStorage.kmsKeyID == $inputs.disk_kms_key_arn and
    .spec.networkPolicy == "DefaultAllow" and .spec.networkPolicyEventLogs == "Enabled") and
  all(.[2:4][]; .kind == "NodePool" and .spec.template.spec.nodeClassRef ==
    {group:"eks.amazonaws.com", kind:"NodeClass", name:"catalog"}) and
  .[2].spec.weight > .[3].spec.weight and
  .[2].spec.template.spec.taints == [{key:"CriticalAddonsOnly", effect:"NoSchedule"}] and
  .[3].spec.template.spec.taints == null and
  (.[4] | .apiVersion == "storage.k8s.io/v1" and .kind == "StorageClass" and
    .metadata.name == "catalog-gp3" and
    .metadata.annotations["storageclass.kubernetes.io/is-default-class"] == "true" and
    .provisioner == "ebs.csi.eks.amazonaws.com" and
    .volumeBindingMode == "WaitForFirstConsumer" and .allowVolumeExpansion == true and
    .allowedTopologies == [{matchLabelExpressions: [{key:"eks.amazonaws.com/compute-type", values:["auto"]}]}] and
    .parameters == {type:"gp3", encrypted:"true", kmsKeyId:$inputs.disk_kms_key_arn})
' <<<"$objects" >/dev/null

for mutation in '.disk_kms_key_arn=null' '.disk_kms_key_arn="alias/aws/ebs"'   '.node_role_name=""' '.subnet_ids=[]' '.subnet_ids=[null]' '.cluster_security_group_id=null'; do
  if jq "$mutation" <<<"$inputs" | jq -e -f "$filter" >/dev/null 2>&1; then
    echo "Accepted invalid input: $mutation" >&2
    exit 1
  fi
done

# Exercise Atmos, Helmfile and the local chart together in the pinned toolchain.
if [[ ${1:-} == --render ]]; then
  # Bootstrap must work before EKS installs the VolumeSnapshotClass CRD.
  rendered=$(atmos helmfile template "$component" -s ci-use1-test --global-options '--selector name=eks-auto-mode')
  ./scripts/policy.sh eks-storage ci-use1-test <<<"$rendered"
  # Check both pipelines before diff so a parser error after valid objects fails lint.
  expected=$(jq -cS '.[]' <<<"$objects" | sort)
  actual=$(grep '^{' <<<"$rendered" | jq -cS . | sort)
  diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$actual")
  snapshots=$(atmos helmfile template "$component" -s ci-use1-test --global-options '--selector name=eks-snapshot-class')
  grep '^{' <<<"$snapshots" | jq -se '
    length == 1 and
    (.[0] | .apiVersion == "snapshot.storage.k8s.io/v1" and .kind == "VolumeSnapshotClass" and
      .metadata.name == "catalog-ebs" and .metadata.labels["velero.io/csi-volumesnapshot-class"] == "true" and
      .driver == "ebs.csi.eks.amazonaws.com" and .deletionPolicy == "Delete")
  ' >/dev/null
fi
