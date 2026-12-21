# Kubernetes objects only exist after the aws/eks apply. Check the Helmfile
# plan against the disk key read from state (scripts/policy.sh eks-storage).
package plan.eks_storage

import rego.v1

one(kind) := objects[0] if {
	objects := [o | some o in input.manifests; o.kind == kind]
	count(objects) == 1
}

# METADATA
# title: Auto Mode nodes and the default StorageClass use the cluster disk key
# custom:
#   controls: [CC6.1, disk-encryption]
#   clouds: [aws]
deny contains "Auto Mode needs the cluster disk key on the NodeClass and encrypted default StorageClass (D17)" if {
	input.component == "k8s/eks-auto-mode"
	not encrypted
}

encrypted if {
	regex.match("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[a-f0-9-]+$", input.disk_kms_key_arn)
	one("NodeClass").spec.ephemeralStorage.kmsKeyID == input.disk_kms_key_arn
	storage := one("StorageClass")
	storage.provisioner == "ebs.csi.eks.amazonaws.com"
	storage.metadata.annotations["storageclass.kubernetes.io/is-default-class"] == "true"
	storage.parameters.encrypted == "true"
	storage.parameters.kmsKeyId == input.disk_kms_key_arn
}
