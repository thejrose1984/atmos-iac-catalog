package plan.eks_storage_test

import data.plan.eks_storage
import rego.v1

key := "arn:aws:kms:us-east-1:123456789012:key/12345678-1234-1234-1234-123456789012"

node := {"kind": "NodeClass", "spec": {"ephemeralStorage": {"kmsKeyID": key}}}

storage := {
	"kind": "StorageClass",
	"provisioner": "ebs.csi.eks.amazonaws.com",
	"metadata": {"annotations": {"storageclass.kubernetes.io/is-default-class": "true"}},
	"parameters": {"encrypted": "true", "kmsKeyId": key},
}

plan(objects) := {"component": "k8s/eks-auto-mode", "disk_kms_key_arn": key, "manifests": objects}

test_same_key if {
	count(eks_storage.deny) == 0 with input as plan([node, storage])
}

test_missing_or_duplicate_class if {
	every objects in [[storage], [node], [node, storage, storage], [node, node, storage]] {
		count(eks_storage.deny) == 1 with input as plan(objects)
	}
}

test_wrong_disk_key_or_storage_settings if {
	every change in [
		{"parameters": {"encrypted": "false"}},
		{"parameters": {"kmsKeyId": null}},
		{"parameters": {"kmsKeyId": "other"}},
		{"provisioner": "ebs.csi.aws.com"},
		{"metadata": {"annotations": {"storageclass.kubernetes.io/is-default-class": "false"}}},
	] {
		count(eks_storage.deny) == 1 with input as plan([node, object.union(storage, change)])
	}
	count(eks_storage.deny) == 1 with input as plan([object.union(node, {"spec": {"ephemeralStorage": {"kmsKeyID": "other"}}}), storage])
}
