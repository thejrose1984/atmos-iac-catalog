# The Kubernetes version rule (ADR 0001, D5), on SOC 2 stacks. EKS doesn't
# upgrade the control plane by itself, so its pinned minor must not run into
# extended support. AKS Automatic and GKE Autopilot upgrade themselves:
# kubernetes_version is only the version they start on.
#
# data.k8s_support is compliance/k8s-support.yaml, which Atmos (mixins/policy)
# and scripts/policy.sh load beside the rules. If it's missing, every version
# fails.
package stack.kubernetes

import data.stack.cluster
import rego.v1

notice_days := 60

version := object.get(cluster.vars, "kubernetes_version", null)

# METADATA
# title: EKS runs a Kubernetes version in standard support
# custom:
#   controls: [CC7.1, supported-kubernetes]
#   clouds: [aws]
#   profiles: [soc2]
deny contains msg if {
	cluster.profiles.soc2 == true
	is_eks
	not supported
	msg := sprintf("soc2: kubernetes_version %v must be a quoted minor in compliance/k8s-support.yaml with more than %d days of EKS standard support left (D5)", [version, notice_days])
}

is_eks if "aws/eks" in {object.get(cluster.metadata, "component", ""), object.get(input, "component", "")}

# A fork's own cluster component says its cloud in settings.cloud (D1, D13).
is_eks if {
	cluster.is_cluster
	object.get(input, ["settings", "cloud"], "") == "aws"
}

supported if {
	is_string(version)
	ends := time.parse_rfc3339_ns(sprintf("%sT00:00:00Z", [data.k8s_support.aws[version]]))
	ends - time.now_ns() > (((notice_days * 24) * 3600) * 1000) * 1000000
}
