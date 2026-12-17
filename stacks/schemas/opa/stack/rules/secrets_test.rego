package stack.secrets_test

import data.stack.secrets
import rego.v1

fails(doc) if count(secrets.deny) > 0 with input as doc

# Test values are assembled, so no scanner mistakes them for real ones.
fake := {
	"key": concat("", ["-----BEGIN RSA ", "PRIVATE KEY-----\nx"]),
	"aws": concat("", ["AKIA", "ABCDEFGHIJKLMNOP"]),
	"github": concat("", ["ghp", "_", "abcdefghijklmnopqrstuvwxyz0123456789"]),
	"github_fine": concat("", ["github", "_pat_", "abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuv"]),
	"google": concat("", ["AIza", "abcdefghijklmnopqrstuvwxyz012345678"]),
	"slack": concat("", ["xoxb", "-1234567890-abc"]),
	"azure": concat("", ["AccountName=a;AccountKey", "=abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqr=="]),
	"jwt": concat("", ["eyJ", "hbGciOiJIUzI1", ".eyJ", "zdWIiOiIxMjM0", ".sig"]),
}

test_each_credential_fails_under_any_name if {
	every _, value in fake { fails({"vars": {"note": value}}) }
}

test_every_pattern_is_covered if {
	every _, pattern in secrets.secret_values {
		some value in fake
		regex.match(pattern, value)
	}
}

test_secret_names_fail if {
	every name in ["password", "db_password", "github_token", "api_key", "apikey", "client_secret", "secret_access_key", "PASSWORD", "kopia-passphrase"] {
		fails({"vars": {name: "hunter2"}})
	}
}

test_every_section_is_checked if {
	every section in secrets.sections { fails({section: {"a": [{"password": "hunter2"}]}}) }
}

test_list_under_secret_name_fails if fails({"vars": {"password": ["hunter2"]}})

test_references_and_settings_pass if {
	count(secrets.deny) == 0 with input as {"vars": {
		"password": "arn:aws:secretsmanager:us-east-1:111111111111:secret:db",
		"client_secret": "https://acme.vault.azure.net/secrets/app",
		"secret_data": "projects/acme/secrets/app/versions/1",
		"password_secret_arn": "x", "token_ttl": "1h", "secret_name": "kopia",
		"api_key": "", "db_password": null, "rotate_password": true,
		"public_key": "-----BEGIN PUBLIC KEY-----",
	}}
}

test_message_never_shows_the_value if {
	msgs := secrets.deny with input as {"vars": {"db": {"password": "hunter2"}, "note": fake.aws}}
	count(msgs) == 2
	every m in msgs {
		not contains(m, "hunter2")
		not contains(m, fake.aws)
	}
	some m in msgs
	startswith(m, "vars.db.password ")
}

test_number_under_secret_name_fails if {
	fails({"vars": {"db_password": 123456}})
	count(secrets.deny) == 0 with input as {"vars": {"zone_count": 3, "rotate_password": false}}
}
