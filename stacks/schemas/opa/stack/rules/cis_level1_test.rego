package stack.cis_level1_test

import data.stack.cis_level1
import rego.v1

good := {"audit_logs": true, "local_accounts": false, "secrets_encryption": true, "image_scanning": "inspector"}

doc(vars) := {"metadata": {"component": "gcp/gke"}, "settings": {"compliance": {"cis-level1": true}}, "vars": vars}

test_good_passes if count(cis_level1.deny) == 0 with input as doc(good)

test_each_bad_or_missing_value_fails if {
	every name, value in {"audit_logs": false, "local_accounts": true, "secrets_encryption": false, "image_scanning": ""} {
		every vars in [object.remove(good, [name]), object.union(good, {name: value})] {
			msgs := cis_level1.deny with input as doc(vars)
			count(msgs) == 1
			every m in msgs { contains(m, name) }
		}
	}
}

test_off_without_the_profile if {
	count(cis_level1.deny) == 0 with input as object.union(doc({}), {"settings": {"compliance": {"cis-level1": false, "soc2": true}}})
}

test_other_components_pass if {
	count(cis_level1.deny) == 0 with input as object.union(doc({}), {"metadata": {"component": "gcp/network"}})
}
