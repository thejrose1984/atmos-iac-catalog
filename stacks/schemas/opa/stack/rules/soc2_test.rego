package stack.soc2_test

import data.stack.soc2
import rego.v1

good := {
	"secrets_encryption": true, "audit_logs": true, "local_accounts": false,
	"audit_log_retention_days": 365, "kms_rotation_days": 365,
	"disk_encryption_cmk": true, "deletion_protection": true,
	"alert_destination": "arn:aws:sns:us-east-1:111111111111:alerts",
	"threat_detection": "guardduty", "audit_log_export": "log-archive",
	"image_signing": {"cosign": {"keys": ["release.pub"]}},
	"image_scanning": "inspector", "zone_count": 3, "backup": {"enabled": true},
}

cluster(component, vars) := {
	"metadata": {"component": component},
	"settings": {"compliance": {"soc2": true}},
	"vars": vars,
}

test_good_passes_on_every_cloud if {
	every c in ["aws/eks", "azure/aks", "gcp/gke"] {
		count(soc2.deny) == 0 with input as cluster(c, good)
	}
}

# Each bad value fails with exactly one message, about that input.
bad := {
	"secrets_encryption": [false, "true", null],
	"audit_logs": [false], "local_accounts": [true, "false"],
	"audit_log_retention_days": [364, "365"],
	"kms_rotation_days": [366, 0, "90"],
	"disk_encryption_cmk": [false], "deletion_protection": [false],
	"alert_destination": ["", "  "], "threat_detection": [""],
	"audit_log_export": [""], "image_scanning": ["", null],
	"image_signing": [
		{}, "cosign", [{"keys": ["release.pub"]}], {"cosign": {}}, {"cosign": {"keys": []}}, {"cosign": {"keys": [" "]}},
		{"cosign": {"keys": ["release.pub"]}, "notation": {"certificates": []}},
	],
	"zone_count": [2, "3"],
	"backup": [{"enabled": false}, {}],
}

test_each_bad_value_fails if {
	every name, values in bad {
		every value in values {
			msgs := soc2.deny with input as cluster("aws/eks", object.union(object.remove(good, [name]), {name: value}))
			count(msgs) == 1
			every m in msgs { contains(m, name) }
		}
	}
}

test_each_missing_input_fails if {
	every name, _ in good {
		msgs := soc2.deny with input as cluster("gcp/gke", object.remove(good, [name]))
		count(msgs) == 1
	}
}

test_every_input_is_covered if object.keys(good) == object.keys(bad)

test_fork_cluster_by_inheritance if {
	count(soc2.deny) == count(good) with input as {
		"metadata": {"component": "acme/eks-nodes", "inherits": ["k8s-cluster/defaults"]},
		"settings": {"compliance": {"soc2": true}}, "vars": {},
	}
}

test_component_without_metadata if {
	count(soc2.deny) == count(good) with input as {"component": "aws/eks", "settings": {"compliance": {"soc2": true}}}
}

test_off_without_profile if {
	count(soc2.deny) == 0 with input as object.union(cluster("aws/eks", {}), {"settings": {"compliance": {"soc2": false}}})
	count(soc2.deny) == 0 with input as {"metadata": {"component": "aws/eks"}, "vars": {}}
}

test_other_components_pass if count(soc2.deny) == 0 with input as cluster("aws/network", {})

test_list_of_profiles_fails if {
	msgs := soc2.deny with input as {"settings": {"compliance": ["soc2"]}}
	some m in msgs
	contains(m, "must be a map")
}

test_non_boolean_profile_fails if {
	count(soc2.deny) == 1 with input as {"settings": {"compliance": {"soc2": "true"}}}
}
