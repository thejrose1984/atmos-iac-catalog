package stack.profiles_test

import data.stack.profiles
import rego.v1

one_failure(compliance, text) if {
	msgs := profiles.deny with input as {"settings": {"compliance": compliance}}
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

test_known_profiles_pass if {
	count(profiles.deny) == 0 with input as {"settings": {"compliance": {"soc2": true, "cis-level1": false}}}
	count(profiles.deny) == 0 with input as {"settings": {}}
	count(profiles.deny) == 0 with input as {}
}

test_list_fails if one_failure(["soc2"], "must be a map")

test_non_boolean_fails if one_failure({"soc2": "true"}, "settings.compliance.soc2 must be true or false")

test_unknown_profile_fails if one_failure({"soc-2": true}, "settings.compliance.soc-2 isn't a profile")
