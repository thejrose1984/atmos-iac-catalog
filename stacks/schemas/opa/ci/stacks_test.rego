package ci.stacks_test

import data.ci.stacks
import rego.v1

wiring := {"schema_type": "opa", "schema_path": "stack/main.rego", "module_paths": ["stack/rules", "../../../compliance/k8s-support.yaml"]}

doc(config) := {"s": {"components": {"terraform": {"c": config}}}}

component(change) := {"vars": {}, "settings": {"validation": {"catalog-policy": object.union(wiring, change)}}}

test_wired_passes if count(stacks.deny) == 0 with input as doc(component({}))

test_unwired_fails if {
	every config in [{"vars": {}}, component({"disabled": true}), component({"schema_path": "x.rego"}), component({"schema_type": "jsonschema"}), component({"module_paths": []}), component({"module_paths": ["stack/rules"]})] {
		count(stacks.deny) == 1 with input as doc(config)
	}
}

test_policy_runs_even_when_disabled if {
	msgs := stacks.deny with input as doc(object.union(component({"disabled": true}), {"vars": {"password": "x"}}))
	count(msgs) == 2
}

test_abstract_is_skipped_but_not_alone if {
	abstract := {"metadata": {"type": "abstract"}}
	count(stacks.deny) == 0 with input as {"s": {"components": {"terraform": {"a": abstract, "c": component({})}}}}
	stacks.deny == {"no deployable components found; nothing was checked"} with input as doc(abstract)
}
