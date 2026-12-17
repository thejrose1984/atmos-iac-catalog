# Secret values never go in stack configuration (ADR 0001, D17): vars reach
# the plan and the state, and the rest is in git. Applies to every stack.
#
# Messages name the path, never the value. No exception waives this rule.
package stack.secrets

import rego.v1

# `auth`, `process_env` and the CLI config are Atmos's own, not the stack's.
sections := ["vars", "env", "settings", "backend", "remote_state_backend", "providers", "generate", "tf_cli_vars"]

secret_name := `(?i)(^|[_-])(password|passwd|passphrase|token|api_?key|access_key|secret_key|secret_access_key|account_key|private_key|client_secret|secret_string|secret_value|secret_data|connection_string)$`

# A value that points at a secret instead of holding one.
reference := `^(arn:[a-z-]+:|projects/[^/]+/secrets/|https://[a-z0-9-]+\.vault\.azure\.net/)`

secret_values := {
	"a private key": `-----BEGIN [A-Z ]*PRIVATE KEY-----`,
	"an AWS access key ID": `\b(AKIA|ASIA)[A-Z0-9]{16}\b`,
	"a GitHub token": `\b(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})`,
	"a Google API key": `\bAIza[A-Za-z0-9_-]{35}`,
	"a Slack token": `\bxox[abeoprs]-[A-Za-z0-9-]{10,}`,
	"an Azure storage key": `AccountKey=[A-Za-z0-9+/=]{40,}`,
	"a JSON Web Token": `\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.`,
}

# Strings, and numbers as text: YAML reads an unquoted 123456 as a number.
strings_in contains [path, text(value)] if {
	some section in sections
	walk(object.get(input, section, {}), [rest, value])
	path := array.concat([section], rest)
}

text(value) := value if is_string(value)

text(value) := sprintf("%v", [value]) if is_number(value)

# The nearest name above a value: for a list item, the list's.
name_of(path) := [p | some p in path; is_string(p)][count([p | some p in path; is_string(p)]) - 1]

dotted(path) := concat(".", [sprintf("%v", [p]) | some p in path])

# METADATA
# title: No value under a secret-like name in stack configuration
# custom:
#   controls: [CC6.1, no-secrets-in-state]
#   profiles: []
deny contains msg if {
	some [path, value] in strings_in
	trim_space(value) != ""
	regex.match(secret_name, name_of(path))
	not regex.match(reference, value)
	msg := sprintf("%s holds a secret value; pass a secret's ID or ARN, or write it through a write-only attribute (D17)", [dotted(path)])
}

# METADATA
# title: No recognizable credential anywhere in stack configuration
# custom:
#   controls: [CC6.1, no-secrets-in-state]
#   profiles: []
deny contains msg if {
	some [path, value] in strings_in
	some kind, pattern in secret_values
	regex.match(pattern, value)
	msg := sprintf("%s contains %s; secret values never go in stack configuration (D17)", [dotted(path), kind])
}
