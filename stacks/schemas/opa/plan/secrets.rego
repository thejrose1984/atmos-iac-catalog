# Secret values never enter Terraform state (ADR 0001, D17). Reads the plan as
# JSON (`<engine> show -json`) and fails any sensitive value it would store.
#
# Input (scripts/policy.sh plan builds it):
#   {"component": "aws/eks", "today": "2026-12-17", "plan": {...}, "exceptions": [...]}
#
# Both engines mark every sensitive attribute in `after_sensitive`, including
# unset and write-only ones, so a mark counts only if the value is set or will
# be known after the apply. Messages never include a value.
package plan.secrets

import rego.v1

# Attributes that always hold a secret, flagged even if a provider forgets to
# mark them sensitive. Each has an ephemeral or write-only alternative.
secret_attributes := {
	"random_password": {"result", "bcrypt_hash"},
	"tls_private_key": {"private_key_pem", "private_key_openssh", "private_key_pem_pkcs8"},
	"aws_secretsmanager_secret_version": {"secret_string", "secret_binary"},
	"azurerm_key_vault_secret": {"value"},
	"google_secret_manager_secret_version": {"secret_data"},
}

empty_values := {null, "", [], {}}

resource_changes := object.get(input.plan, "resource_changes", [])

# Everything but a removal leaves the resource in state, `no-op` included.
kept contains rc if {
	some rc in resource_changes
	not object.get(rc.change, "after", null) == null
}

# The value at `path` will be in state: set now, or known after the apply
# (then the path, or something above it, is marked unknown).
stored(change, path) if {
	value := object.get(change.after, path, null)
	not value in empty_values
}

stored(change, path) if {
	some i in numbers.range(0, count(path))
	object.get(change, array.concat(["after_unknown"], array.slice(path, 0, i)), false) == true
}

dotted(path) := concat(".", [sprintf("%v", [p]) | some p in path])

found contains [rc.address, dotted(path)] if {
	some rc in kept
	walk(object.get(rc.change, "after_sensitive", {}), [path, marked])
	marked == true
	stored(rc.change, path)
}

found contains [rc.address, attribute] if {
	some rc in kept
	some attribute in secret_attributes[rc.type]
	stored(rc.change, [attribute])
}

# Data sources read during the plan are already in its copy of the state.
modules contains module if {
	walk(object.get(input.plan, ["prior_state", "values", "root_module"], {}), [_, module])
	is_object(module)
	is_array(object.get(module, "resources", null))
}

found contains [r.address, dotted(path)] if {
	some module in modules
	some r in module.resources
	r.mode == "data"
	walk(object.get(r, "sensitive_values", {}), [path, marked])
	marked == true
	not object.get(r.values, path, null) in empty_values
}

# State stores outputs too, even those marked sensitive.
found contains [sprintf("output.%s", [name]), "value"] if {
	some name, change in object.get(input.plan, "output_changes", {})
	walk(object.get(change, "after_sensitive", false), [path, marked])
	marked == true
	output_stored(change, path)
}

output_stored(change, path) if stored(change, path)

output_stored(change, []) if not object.get(change, "after", null) in empty_values

excepted(address, attribute) if {
	some e in input.exceptions
	e.kind == "secret-in-state"
	e.component == input.component
	e.address == address
	e.attribute == attribute
	e.expires > input.today
}

# METADATA
# title: No secret value stored in Terraform state
# custom:
#   controls: [CC6.1, no-secrets-in-state]
deny contains msg if {
	some [address, attribute] in found
	not excepted(address, attribute)
	msg := sprintf("%s: %s would be stored in state; use a reference or a write-only attribute, or add a secret-in-state exception (D17)", [address, attribute])
}

# METADATA
# title: The plan is complete enough to judge
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains "not a plan from `show -json`, or the plan failed; nothing was checked" if not usable

usable if {
	is_string(input.plan.format_version)
	is_object(input.plan.planned_values)
	not object.get(input.plan, "errored", false) == true
}
