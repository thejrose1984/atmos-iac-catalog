# The compliance profiles a stack turns on in settings.compliance (ADR 0001, D6).
# A profile that is misspelled or lost in a merge would check nothing.
package stack.profiles

import data.stack.cluster.profiles
import rego.v1

known := {"soc2", "cis-level1"}

# METADATA
# title: Compliance profiles are declared so that they can't be dropped
# custom:
#   controls: [CC5.2, control-enforcement]
#   profiles: []
deny contains msg if {
	not is_object(profiles)
	msg := "settings.compliance must be a map such as {soc2: true}; Atmos replaces lists when it merges, which drops profiles (D6)"
}

# METADATA
# title: Compliance profiles are on or off
# custom:
#   controls: [CC5.2, control-enforcement]
#   profiles: []
deny contains msg if {
	is_object(profiles)
	some name, value in profiles
	not is_boolean(value)
	msg := sprintf("settings.compliance.%s must be true or false (D6)", [name])
}

# METADATA
# title: Compliance profiles exist
# custom:
#   controls: [CC5.2, control-enforcement]
#   profiles: []
deny contains msg if {
	is_object(profiles)
	some name in (object.keys(profiles) - known)
	msg := sprintf("settings.compliance.%s isn't a profile; use one of %s (D6)", [name, concat(", ", sort(known))])
}
