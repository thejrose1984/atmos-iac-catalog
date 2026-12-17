package ci.cis_test

import data.ci.cis
import rego.v1

# Made-up items: the catalog ships no CIS content (D13). The schema here holds
# only what the rules rely on; scripts/test-policy.sh uses the real one.
schema := {"type": "object", "required": ["cloud", "version", "level1_items", "items"]}

items := [
	{"id": "1.1", "summary": "made up", "status": "provider", "statement": "https://example.com"},
	{"id": "1.2", "summary": "made up", "status": "catalog", "control": "audit-logging", "layer": "stack"},
]

mapping := {"cloud": "aws", "benchmark": "Made up", "version": "0.0.1", "level1_items": 2, "items": items}

path := "compliance/cis.d/acme/aws-0.0.1.yaml"

cluster(change) := object.union({"metadata": {"component": "aws/eks"}, "settings": {"compliance": {"cis-level1": true}}}, change)

doc(file, m, config) := {
	"schema": schema,
	"controls": {"controls": [{"id": "audit-logging"}, {"id": "pod-security"}, {"id": "key-rotation"}, {"id": "no-secrets-in-state"}]},
	"rules": [
		{"layer": "stack", "controls": ["CC7.2", "audit-logging"], "clouds": ["aws", "gcp"], "profiles": ["cis-level1"]},
		{"layer": "stack", "controls": ["CC6.1", "key-rotation"], "clouds": ["aws"], "profiles": ["soc2"]},
		{"layer": "stack", "controls": ["CC6.1", "no-secrets-in-state"], "clouds": ["aws"], "profiles": []},
		{"layer": "plan", "controls": ["CC6.1", "no-secrets-in-state"], "clouds": ["aws"]},
	],
	"files": [{"path": file, "content": yaml.marshal(m)}],
	"stacks": {"s": {"components": {"terraform": {"c": config}}}},
}

one_failure(d, text) if {
	msgs := cis.deny with input as d
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

with_item(change) := object.union(mapping, {"items": [items[0], object.union(items[1], change)]})

test_good_mapping_passes if count(cis.deny) == 0 with input as doc(path, mapping, cluster({}))

test_no_mappings_and_no_profile_passes if {
	count(cis.deny) == 0 with input as object.union(doc(path, mapping, {"metadata": {"component": "aws/eks"}}), {"files": []})
}

test_bad_mappings_fail if {
	off := {"vars": {}}
	one_failure(doc(path, with_item({"control": "nope"}), off), "control nope isn't in")
	one_failure(doc(path, with_item({"layer": "plan"}), off), "no plan rule that runs under cis-level1 enforces audit-logging on aws yet")
	one_failure(doc(path, with_item({"control": "pod-security"}), off), "no stack rule that runs under cis-level1 enforces pod-security")
	one_failure(doc(path, with_item({"id": "1.1"}), off), "item 1.1 is listed twice")
	one_failure(doc(path, object.union(mapping, {"level1_items": 3}), off), "has 2 items, but level1_items")
	one_failure(doc("compliance/cis.d/aws-0.0.1.yaml", mapping, off), "must be compliance/cis.d/<adopter>/")
	one_failure(doc("compliance/cis.d/acme/gcp-0.0.1.yaml", mapping, off), "its name must be aws-0.0.1.yaml")
	one_failure(doc(path, object.remove(mapping, ["items"]), off), "items is required")
}

# A soc2 rule doesn't run on a stack with only cis-level1 on; a rule for every
# stack, or a plan rule, does.
test_rule_must_run_under_the_profile if {
	one_failure(doc(path, with_item({"control": "key-rotation"}), {"vars": {}}), "no stack rule that runs under cis-level1 enforces key-rotation")
	count(cis.deny) == 0 with input as doc(path, with_item({"control": "no-secrets-in-state"}), {"vars": {}})
	count(cis.deny) == 0 with input as doc(path, with_item({"control": "no-secrets-in-state", "layer": "plan"}), {"vars": {}})
}

# The rule exists, but not for this cloud.
test_rule_for_another_cloud_does_not_count if {
	one_failure(doc("compliance/cis.d/acme/azure-0.0.1.yaml", object.union(mapping, {"cloud": "azure"}), {"vars": {}}), "on azure yet")
}

test_unreadable_mapping_fails if {
	every content in ["a: [", "", "- x", yaml.marshal(json.marshal(mapping))] {
		one_failure(object.union(doc(path, mapping, {"vars": {}}), {"files": [{"path": path, "content": content}]}), "isn't a readable YAML map")
	}
}

test_cluster_needs_a_mapping_for_its_cloud if {
	one_failure(object.union(doc(path, mapping, cluster({})), {"files": []}), "no valid mapping for aws")
	one_failure(doc(path, mapping, cluster({"metadata": {"component": "gcp/gke"}})), "no valid mapping for gcp")
}

# An invalid mapping doesn't count as one.
test_invalid_mapping_does_not_satisfy_a_cluster if {
	msgs := cis.deny with input as doc(path, object.remove(mapping, ["items"]), cluster({}))
	some m in msgs
	contains(m, "no valid mapping for aws")
}

test_fork_cluster_names_its_cloud if {
	fork := {"metadata": {"component": "acme/eks-nodes", "inherits": ["k8s-cluster/defaults"]}}
	one_failure(doc(path, mapping, cluster(fork)), "set settings.cloud")
	count(cis.deny) == 0 with input as doc(path, mapping, cluster(object.union(fork, {"settings": {"cloud": "aws"}})))
}

test_abstract_and_off_are_skipped if {
	every change in [{"metadata": {"type": "abstract"}}, {"settings": {"compliance": {"cis-level1": false}}}] {
		count(cis.deny) == 0 with input as object.union(doc(path, mapping, cluster(change)), {"files": []})
	}
}

test_other_components_need_no_mapping if {
	count(cis.deny) == 0 with input as object.union(doc(path, mapping, cluster({"metadata": {"component": "aws/network"}})), {"files": []})
}
