# Runs the stack policy on every component of every deploy stack, and fails one
# that isn't wired to it. Atmos runs that policy before a plan or apply, but
# `atmos validate stacks` doesn't, and a component can disable it.
#
# Input: `atmos describe stacks --format json`. Abstract components are never
# deployed, so they're skipped.
package ci.stacks

import rego.v1

components contains {"stack": stack, "type": type, "name": name, "config": config} if {
	some stack, s in input
	some type, group in s.components
	some name, config in group
	not object.get(config, ["metadata", "type"], "") == "abstract"
}

label(c) := sprintf("%s %s/%s", [c.stack, c.type, c.name])

wired(config) if {
	v := config.settings.validation["catalog-policy"]
	v.schema_type == "opa"
	v.schema_path == "stack/main.rego"
	v.module_paths == ["stack/rules", "../../../compliance/k8s-support.yaml"]
	not object.get(v, "disabled", false) == true
}

# METADATA
# title: Every deployable component passes the stack policy
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in components
	some m in data.atmos.errors with input as c.config
	msg := sprintf("%s: %s", [label(c), m])
}

# METADATA
# title: Every deployable component runs the stack policy before a plan
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in components
	c.type in {"terraform", "helmfile"}
	not wired(c.config)
	msg := sprintf("%s: the stack policy is missing, changed or disabled; import mixins/policy (D6)", [label(c)])
}

# METADATA
# title: There are stacks to check
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains "no deployable components found; nothing was checked" if count(components) == 0
