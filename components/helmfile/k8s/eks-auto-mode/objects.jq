# The Helmfile values template passes only the four aws/eks outputs.
def matches($pattern): type == "string" and test($pattern);
def check($valid; $message): if $valid then . else error($message) end;

def pool($name; $system):
  {
    apiVersion: "karpenter.sh/v1",
    kind: "NodePool",
    metadata: {name: $name},
    spec: {
      weight: (if $system then 20 else 10 end),
      template: {
        spec: ({
          nodeClassRef: {group: "eks.amazonaws.com", kind: "NodeClass", name: "catalog"},
          requirements: [
            {key: "kubernetes.io/os", operator: "In", values: ["linux"]},
            {key: "kubernetes.io/arch", operator: "In", values: ["amd64"]},
            {key: "karpenter.sh/capacity-type", operator: "In", values: ["on-demand"]}
          ]
        } + if $system then {
          taints: [{key: "CriticalAddonsOnly", effect: "NoSchedule"}]
        } else {} end)
      }
    }
  };

check(.node_role_name | matches("^[A-Za-z0-9+=,.@_-]{1,64}$"); "Missing or invalid EKS node role")
| check(.cluster_security_group_id | matches("^sg-[0-9a-f]+$"); "Expected the cluster security group")
| check(.subnet_ids | type == "array" and length > 0 and all(.[]; matches("^subnet-[0-9a-f]+$")); "Expected private subnet IDs")
| check(.disk_kms_key_arn | matches("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[a-f0-9-]+$"); "D17 requires the EKS disk KMS key ARN")
| [
    {
      apiVersion: "v1",
      kind: "ConfigMap",
      metadata: {name: "amazon-vpc-cni", namespace: "kube-system"},
      data: {"enable-network-policy-controller": "true"}
    },
    {
      apiVersion: "eks.amazonaws.com/v1",
      kind: "NodeClass",
      metadata: {name: "catalog"},
      spec: {
        role: .node_role_name,
        subnetSelectorTerms: (.subnet_ids | sort | map({id: .})),
        securityGroupSelectorTerms: [{id: .cluster_security_group_id}],
        ephemeralStorage: {size: "80Gi", kmsKeyID: .disk_kms_key_arn},
        networkPolicy: "DefaultAllow",
        networkPolicyEventLogs: "Enabled"
      }
    },
    pool("catalog-system"; true),
    pool("catalog-general"; false),
    {
      apiVersion: "storage.k8s.io/v1",
      kind: "StorageClass",
      metadata: {
        name: "catalog-gp3",
        annotations: {"storageclass.kubernetes.io/is-default-class": "true"}
      },
      provisioner: "ebs.csi.eks.amazonaws.com",
      volumeBindingMode: "WaitForFirstConsumer",
      allowVolumeExpansion: true,
      allowedTopologies: [{
        matchLabelExpressions: [{key: "eks.amazonaws.com/compute-type", values: ["auto"]}]
      }],
      parameters: {type: "gp3", encrypted: "true", kmsKeyId: .disk_kms_key_arn}
    }
  ]
