# A second plan after an apply changes nothing (ADR 0001, D7). The emulator
# job plans each component again once it is applied; a change then means the
# code and what the service keeps disagree, so every later plan would change
# it again. Where an emulator doesn't keep an attribute, that is an
# `emulator-gap` exception with an expiry and the upstream issue.
#
# Input (scripts/policy.sh replan builds it): the same as the plan policy.
package ci.drift

import rego.v1

resource_changes := object.get(input.plan, "resource_changes", [])

changes contains rc if {
	some rc in resource_changes
	not rc.change.actions in [["no-op"], ["read"]]
}

# Top-level attributes whose value differs, or that will be known only after
# the apply.
changed(change) := {k |
	some k, v in object.get(change, "after", {})
	v != object.get(object.get(change, "before", {}), k, null)
} | {k |
	some k, v in object.get(change, "after_unknown", {})
	unknown(v)
}

unknown(true)

unknown(v) if {
	walk(v, [_, leaf])
	leaf == true
}

gap(address, attribute) if {
	some e in input.exceptions
	e.kind == "emulator-gap"
	e.component == input.component
	e.address == address
	e.attribute == attribute
	e.expires > input.today
}

# METADATA
# title: A second plan updates nothing the emulator keeps
# custom:
#   controls: [CC8.1, change-control]
deny contains msg if {
	some rc in changes
	rc.change.actions == ["update"]
	attributes := [a | some a in changed(rc.change); not gap(rc.address, a)]
	count(attributes) > 0
	msg := sprintf("%s: a second plan changes %s; fix the drift, or add an emulator-gap exception with the upstream issue (D7)", [rc.address, concat(", ", sort(attributes))])
}

# METADATA
# title: A second plan creates or destroys nothing
# custom:
#   controls: [CC8.1, change-control]
deny contains msg if {
	some rc in changes
	not rc.change.actions == ["update"]
	msg := sprintf("%s: a second plan would %s it (D7)", [rc.address, concat(" and ", rc.change.actions)])
}

# METADATA
# title: The second plan is complete enough to judge
# custom:
#   controls: [CC8.1, change-control]
deny contains "not a plan from `show -json`, or the plan failed; nothing was checked" if not usable

usable if {
	is_string(input.plan.format_version)
	is_object(input.plan.planned_values)
	not object.get(input.plan, "errored", false) == true
}
