package plan.secrets_test

import data.plan.secrets
import rego.v1

# Shapes copied from `show -json` on Terraform 1.17.3 and OpenTofu 1.13.12,
# which agree: unset and write-only attributes are marked sensitive too.
plan(extra) := object.union({"format_version": "1.2", "planned_values": {}}, extra)

doc(extra) := {"component": "aws/x", "today": "2026-12-17", "exceptions": [], "plan": plan(extra)}

version(after, unknown) := {"resource_changes": [{
	"address": "aws_secretsmanager_secret_version.this", "mode": "managed",
	"type": "aws_secretsmanager_secret_version",
	"change": {
		"actions": ["create"], "after": after, "after_unknown": unknown,
		"after_sensitive": {"secret_binary": true, "secret_string": true, "secret_string_wo": true, "version_stages": []},
	},
}]}

unset := {"secret_binary": null, "secret_string": null, "secret_string_wo": null, "secret_string_wo_version": 1}

msg(address, attribute) := sprintf("%s: %s would be stored in state; use a reference or a write-only attribute, or add a secret-in-state exception (D17)", [address, attribute])

plain := msg("aws_secretsmanager_secret_version.this", "secret_string")

test_write_only_passes if count(secrets.deny) == 0 with input as doc(version(unset, {"id": true}))

test_known_value_fails if {
	secrets.deny == {plain} with input as doc(version(object.union(unset, {"secret_string": "x"}), {}))
}

test_unknown_value_fails if {
	secrets.deny == {plain} with input as doc(version(object.remove(unset, ["secret_string"]), {"secret_string": true}))
}

# In state already, and staying there.
test_no_op_fails if {
	p := version(object.union(unset, {"secret_string": "x"}), {})
	rc := object.union(p.resource_changes[0], {"change": {"actions": ["no-op"]}})
	secrets.deny == {plain} with input as doc({"resource_changes": [rc]})
}

test_destroy_passes if {
	count(secrets.deny) == 0 with input as doc({"resource_changes": [{
		"address": "random_password.x", "mode": "managed", "type": "random_password",
		"change": {"actions": ["delete"], "after": null, "after_unknown": {}, "after_sensitive": false},
	}]})
}

test_secret_attribute_without_a_mark_fails if {
	every type, attributes in secrets.secret_attributes {
		every attribute in attributes {
			secrets.deny == {msg("x.y", attribute)} with input as doc({"resource_changes": [{
				"address": "x.y", "mode": "managed", "type": type,
				"change": {"actions": ["create"], "after": {}, "after_unknown": {attribute: true}, "after_sensitive": {}},
			}]})
		}
	}
}

test_nested_value_fails if {
	secrets.deny == {msg("terraform_data.t", "input.a[0]")} with input as doc({"resource_changes": [{
		"address": "terraform_data.t", "mode": "managed", "type": "terraform_data",
		"change": {
			"actions": ["create"], "after": {"input": {"a": ["x"], "b": "ok"}},
			"after_unknown": {"input": {"a": [false]}}, "after_sensitive": {"input": {"a": [true]}},
		},
	}]})
}

# The whole block is unknown, so the mark sits below the unknown.
test_value_inside_unknown_block_fails if {
	count(secrets.deny) == 1 with input as doc({"resource_changes": [{
		"address": "x.y", "mode": "managed", "type": "x",
		"change": {"actions": ["create"], "after": {}, "after_unknown": {"a": true}, "after_sensitive": {"a": {"b": true}}},
	}]})
}

test_data_source_fails if {
	secrets.deny == {msg("module.m.data.x.y", "value")} with input as doc({"prior_state": {"values": {"root_module": {"child_modules": [{"resources": [
		{"address": "module.m.data.x.y", "mode": "data", "values": {"value": "x", "other": null}, "sensitive_values": {"value": true, "other": true}},
	]}]}}}})
}

test_sensitive_output_fails if {
	secrets.deny == {msg("output.o", "value")} with input as doc({"output_changes": {"o": {"after": "x", "after_unknown": false, "after_sensitive": true}}})
	secrets.deny == {msg("output.o", "value")} with input as doc({"output_changes": {"o": {"after_unknown": true, "after_sensitive": true}}})
	count(secrets.deny) == 0 with input as doc({"output_changes": {"o": {"after": "x", "after_unknown": false, "after_sensitive": false}}})
}

exception := {
	"kind": "secret-in-state", "component": "aws/x", "expires": "2027-01-01",
	"address": "aws_secretsmanager_secret_version.this", "attribute": "secret_string",
}

with_exception(change) := object.union(
	doc(version(object.union(unset, {"secret_string": "x"}), {})),
	{"exceptions": [object.union(exception, change)]},
)

test_exact_exception_passes if count(secrets.deny) == 0 with input as with_exception({})

test_other_exceptions_do_not_apply if {
	every change in [
		{"component": "aws/y"}, {"address": "aws_secretsmanager_secret_version.that"},
		{"attribute": "secret_binary"}, {"kind": "gap"}, {"expires": "2026-12-17"},
	] {
		secrets.deny == {plain} with input as with_exception(change)
	}
}

test_unusable_plan_fails if {
	every p in [{}, {"format_version": "1.2"}, plan({"errored": true})] {
		count(secrets.deny) == 1 with input as {"component": "x", "today": "2026-12-17", "exceptions": [], "plan": p}
	}
}

test_empty_plan_passes if count(secrets.deny) == 0 with input as doc({})

test_message_never_shows_the_value if {
	msgs := secrets.deny with input as doc(version(object.union(unset, {"secret_string": "hunter2"}), {}))
	every m in msgs { not contains(m, "hunter2") }
}

prior(resources, changes) := doc({
	"prior_state": {"values": {"root_module": {"resources": resources}}},
	"resource_changes": changes,
})

password := {
	"address": "random_password.p", "mode": "managed", "type": "random_password",
	"values": {"result": "x", "bcrypt_hash": null, "length": 12}, "sensitive_values": {"result": true, "bcrypt_hash": true},
}

# Refresh-only and -target plans leave these out of resource_changes.
test_managed_resource_the_plan_leaves_alone_fails if {
	secrets.deny == {msg("random_password.p", "result")} with input as prior([password], [])
	secrets.deny == {msg("random_password.p", "result")} with input as prior([object.union(object.remove(password, ["sensitive_values"]), {"sensitive_values": {}})], [])
}

test_resource_the_plan_removes_passes if {
	count(secrets.deny) == 0 with input as prior([password], [{
		"address": "random_password.p", "mode": "managed", "type": "random_password",
		"change": {"actions": ["delete"], "after": null, "after_unknown": {}, "after_sensitive": false},
	}])
}

test_value_that_looks_like_a_module_passes if {
	count(secrets.deny) == 0 with input as prior(
		[{
			"address": "terraform_data.t", "mode": "managed", "type": "terraform_data", "sensitive_values": {},
			"values": {"input": {"resources": [{"address": "x.y", "mode": "data", "values": {"value": "x"}, "sensitive_values": {"value": true}}]}},
		}],
		[],
	)
}

test_paths_stay_distinct if {
	secrets.dotted(["input", "a", "b"]) == "input.a.b"
	secrets.dotted(["input", "a.b"]) == `input["a.b"]`
	secrets.dotted(["input", "a", 0]) == "input.a[0]"
	secrets.dotted(["input", "a", "0"]) == `input.a["0"]`
}
