package stack.kubernetes_test

import data.stack.kubernetes
import rego.v1

table := {"aws": {"1.36": "2027-08-02"}}

at(date) := time.parse_rfc3339_ns(sprintf("%sT00:00:00Z", [date]))

eks(version) := {"metadata": {"component": "aws/eks"}, "settings": {"compliance": {"soc2": true}}, "vars": {"kubernetes_version": version}}

refused(doc, date) if {
	msgs := kubernetes.deny with input as doc with data.k8s_support as table with time.now_ns as at(date)
	count(msgs) == 1
	every m in msgs { contains(m, "kubernetes_version") }
}

passes(doc, date) if count(kubernetes.deny) == 0 with input as doc with data.k8s_support as table with time.now_ns as at(date)

test_supported_version_passes if passes(eks("1.36"), "2026-12-18")

# 2027-06-03 is exactly 60 days before the end of support.
test_sixty_days_notice if {
	passes(eks("1.36"), "2027-06-02")
	refused(eks("1.36"), "2027-06-03")
	refused(eks("1.36"), "2027-09-01")
}

# The number 1.36 would pass today, and 1.40 would become 1.4.
test_unlisted_or_unquoted_version_fails if {
	every version in ["1.30", "", null, 1.36, "1.36.2"] {
		refused(eks(version), "2026-12-18")
	}
}

test_missing_version_fails if refused(object.union(object.remove(eks(""), ["vars"]), {"vars": {}}), "2026-12-18")

test_missing_table_fails if {
	count(kubernetes.deny) == 1 with input as eks("1.36") with data.k8s_support as {} with time.now_ns as at("2026-12-18")
}

test_bad_date_is_a_deny_not_an_error if {
	count(kubernetes.deny) == 1 with input as eks("1.36") with data.k8s_support as {"aws": {"1.36": "August"}} with time.now_ns as at("2026-12-18")
}

test_fork_cluster_on_aws if {
	fork := {
		"metadata": {"component": "acme/eks-nodes", "inherits": ["k8s-cluster/defaults"]},
		"settings": {"cloud": "aws", "compliance": {"soc2": true}},
		"vars": {"kubernetes_version": "1.30"},
	}
	refused(fork, "2026-12-18")
}

test_only_eks_on_soc2 if {
	passes(object.union(eks("1.30"), {"settings": {"compliance": {"soc2": false}}}), "2026-12-18")
	passes(object.union(eks("1.30"), {"metadata": {"component": "gcp/gke"}}), "2026-12-18")
}
