package ci.controls_test

import data.ci.controls
import rego.v1

control := {"id": "backups", "title": "t", "criteria": ["A1.2"], "decisions": ["D12"], "cis": ["4.1"]}

rule := {"rule": "r:1", "controls": ["A1.2", "backups"]}

doc(c, r) := {"controls": {"criteria": {"A1.2": {}, "CC6.1": {}}, "controls": c}, "rules": r, "uncited": []}

one_failure(d, text) if {
	msgs := controls.deny with input as d
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

test_good_passes if count(controls.deny) == 0 with input as doc([control], [rule])

test_bad_controls_fail if {
	one_failure(doc([object.union(control, {"cis": ["4.1.1"]})], [rule]), "must be a section")
	one_failure(doc([object.union(control, {"criteria": ["A1.2", "CC9.9"]})], [rule]), "CC9.9 isn't in")
	one_failure(doc([object.union(control, {"extra": 1})], [rule]), "no unknown fields")
	one_failure(doc([control, control], [rule]), "listed twice")
}

test_rule_must_cite_control_and_its_criterion if {
	every ids in [["backups"], ["A1.2"], ["CC6.1", "backups"], ["A1.2", "backups", "typo"], []] {
		one_failure(doc([object.union(control, {"planned": "x"})], [{"rule": "r:1", "controls": ids}]), "r:1: custom.controls")
	}
}

test_uncited_rule_fails if one_failure(object.union(doc([control], [rule]), {"uncited": ["f:9"]}), "f:9")

test_control_without_rule_needs_planned if {
	one_failure(doc([control], []), "has no rule")
	count(controls.deny) == 0 with input as doc([object.union(control, {"planned": "PR 8"})], [])
}

test_two_controls_pass if {
	count(controls.deny) == 0 with input as doc([control, object.union(control, {"id": "other", "planned": "x"})], [rule])
}

test_each_malformed_field_fails if {
	every change in [{"id": "Back Ups"}, {"title": " "}, {"criteria": []}, {"decisions": []}, {"decisions": ["12"]}] {
		msgs := controls.deny with input as doc([object.union(control, change)], [])
		some m in msgs
		contains(m, "needs a kebab-case id")
	}
}

test_stack_rules_name_their_profiles if {
	stack := object.union(rule, {"layer": "stack"})
	count(controls.deny) == 0 with input as doc([control], [object.union(stack, {"profiles": []})])
	count(controls.deny) == 0 with input as doc([control], [object.union(stack, {"profiles": ["soc2", "cis-level1"]})])
	every bad in [null, "soc2", ["soc-2"], {"soc2": true}] {
		one_failure(doc([control], [object.union(stack, {"profiles": bad})]), "custom.profiles must list")
	}
	count(controls.deny) == 0 with input as doc([control], [object.union(rule, {"layer": "plan", "profiles": null})])
}

test_control_that_is_not_a_map_fails if {
	every item in [null, "x", 3, []] {
		msgs := controls.deny with input as doc([item], [])
		some m in msgs
		contains(m, "needs a kebab-case id")
	}
}
