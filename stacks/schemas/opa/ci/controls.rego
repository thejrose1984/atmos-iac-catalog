# compliance/controls.yaml and the rules that cite it agree (ADR 0001, D6).
#
# Input (scripts/policy.sh controls builds it):
#   {"controls": {...}, "rules": [{"rule", "layer", "controls", "profiles"}],
#    "uncited": ["file:line"]}
package ci.controls

import data.stack.profiles
import rego.v1

criteria := object.keys(input.controls.criteria)

by_id := {c.id: c | some c in input.controls.controls}

fields := {"id", "title", "criteria", "decisions", "cis", "planned"}

# METADATA
# title: Control IDs are unique
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some i, a in input.controls.controls
	some j, b in input.controls.controls
	i < j
	a.id == b.id
	msg := sprintf("control %s is listed twice", [a.id])
}

# METADATA
# title: Controls are well formed
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in input.controls.controls
	not well_formed(c)
	msg := sprintf("control %s needs a kebab-case id, title, criteria and decisions, and no unknown fields", [json.marshal(name(c))])
}

name(c) := object.get(c, "id", c) if is_object(c)

name(c) := c if not is_object(c)

well_formed(c) if {
	regex.match(`^[a-z][a-z0-9]*(-[a-z0-9]+)*$`, c.id)
	trim_space(c.title) != ""
	count(c.criteria) > 0
	count(c.decisions) > 0
	every d in c.decisions { regex.match(`^D\d+$`, d) }
	count(object.keys(c) - fields) == 0
}

# METADATA
# title: Controls support known criteria
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in input.controls.controls
	some id in c.criteria
	not id in criteria
	msg := sprintf("control %s: criterion %v isn't in `criteria`", [c.id, id])
}

# METADATA
# title: CIS references are sections, never item numbers
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in input.controls.controls
	some section in object.get(c, "cis", [])
	not regex.match(`^\d+(\.\d+)?$`, section)
	msg := sprintf("control %s: cis %v must be a section such as \"4.1\"; item numbers live in adopters' mappings (D13)", [c.id, section])
}

# METADATA
# title: Every rule cites a control and a criterion it supports
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some r in input.rules
	not cites_both(r.controls)
	msg := sprintf("%s: custom.controls must name a control in compliance/controls.yaml and a SOC 2 criterion that control supports", [r.rule])
}

# METADATA
# title: Every stack rule says which profiles it runs under
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some r in input.rules
	r.layer == "stack"
	not known_profiles(object.get(r, "profiles", null))
	msg := sprintf("%s: custom.profiles must list the profiles the rule runs under, from %s, or be [] if it runs on every stack", [r.rule, concat(", ", sort(profiles.known))])
}

known_profiles(list) if {
	is_array(list)
	every p in list { p in profiles.known }
}

cites_both(ids) if {
	cited := {id | some id in ids; by_id[id]}
	count(cited) > 0
	supported := {x | some id in cited; some x in by_id[id].criteria}
	others := {id | some id in ids} - cited
	count(others) > 0
	count(others - supported) == 0
}

# METADATA
# title: No rule without metadata
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some where in input.uncited
	msg := sprintf("%s: rule has no METADATA with custom.controls (D6)", [where])
}

# METADATA
# title: Every control has a rule or says what is planned
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in input.controls.controls
	object.get(c, "planned", "") == ""
	not enforced(c.id)
	msg := sprintf("control %s has no rule; add one, or say in `planned` what will cover it", [c.id])
}

enforced(id) if {
	some r in input.rules
	id in r.controls
}
