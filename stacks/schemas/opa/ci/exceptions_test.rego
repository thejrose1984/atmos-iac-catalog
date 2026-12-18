package ci.exceptions_test

import data.ci.exceptions
import rego.v1

good := {
	"id": "a", "kind": "gap", "owner": "@acme/security", "controls": ["backups"],
	"created": "2026-12-17", "expires": "2027-12-17", "reason": "why",
}

secret := object.union(good, {
	"kind": "secret-in-state", "component": "aws/x", "address": "x.y", "attribute": "z",
	"no_alternative": "why", "compensating_controls": ["rotated after apply"],
})

doc(list) := {
	"today": "2026-12-17", "controls": {"controls": [{"id": "backups"}]},
	"files": [{"path": "f.yaml", "content": yaml.marshal({"exceptions": list})}],
}

one_failure(list, text) if {
	msgs := exceptions.deny with input as doc(list)
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

test_good_entries_pass if {
	count(exceptions.deny) == 0 with input as doc([good, object.union(secret, {"id": "b"})])
	count(exceptions.deny) == 0 with input as doc([])
}

test_unquoted_dates_pass if {
	content := "exceptions:\n  - {id: a, kind: gap, owner: \"@a\", controls: [backups], created: 2026-12-17, expires: 2027-01-31, reason: why}\n"
	count(exceptions.deny) == 0 with input as object.union(doc([]), {"files": [{"path": "f.yaml", "content": content}]})
}

test_each_missing_field_fails if {
	every name, _ in secret {
		msgs := exceptions.deny with input as doc([object.remove(secret, [name])])
		count(msgs) > 0
	}
}

test_bad_values_fail if {
	one_failure([object.union(good, {"owner": "jo"})], "owner must be")
	one_failure([object.union(good, {"controls": ["nope"]})], "isn't in compliance/controls.yaml")
	one_failure([object.union(good, {"controls": []})], "controls is missing")
	one_failure([object.union(good, {"controls": "backups"})], "controls is missing")
	one_failure([object.union(good, {"reason": " "})], "reason is missing")
	one_failure([object.union(good, {"note": "x"})], "unknown field note")
	one_failure([object.union(good, {"kind": "other"})], "kind must be one of")
	one_failure([object.union(good, {"expires": "2027-02-30"})], "expires must be a date")
	one_failure([object.union(good, {"expires": "2027-12-18"})], "more than a year")
	one_failure([object.union(good, {"created": "2026-12-18"})], "in the future")
}

test_expiry_day_has_expired if {
	one_failure([object.union(good, {"created": "2026-01-01", "expires": "2026-12-17"})], "expired on")
}

test_duplicate_id_across_files_fails if {
	d := doc([good])
	msgs := exceptions.deny with input as object.union(d, {"files": [d.files[0], object.union(d.files[0], {"path": "g.yaml"})]})
	count(msgs) == 2
}

test_unreadable_file_fails if {
	every content in ["", "exceptions: {}", "other: []", "a: [", "exceptions:"] {
		msgs := exceptions.deny with input as object.union(doc([]), {"files": [{"path": "f.yaml", "content": content}]})
		count(msgs) == 1
	}
}

test_bad_list_items_fail if {
	every items in [["ok", " "], ["ok", 1], [null], "x"] {
		one_failure([object.union(secret, {"compensating_controls": items})], "compensating_controls is missing")
	}
}

raw(content) := object.union(doc([]), {"files": [{"path": "f.yaml", "content": content}]})

test_entries_that_are_not_maps_fail if {
	every item in ["null", "x", "3", "true", "[a]"] {
		msgs := exceptions.deny with input as raw(sprintf("exceptions: [%s]\n", [item]))
		msgs == {"f.yaml: entry 1 must be a map of fields"}
	}
}

test_duplicate_keys_fail if {
	entry := "{id: a, kind: gap, owner: \"@a\", controls: [backups], created: 2026-12-17, expires: 2027-01-31, reason: why"
	count(exceptions.deny) == 0 with input as raw(sprintf("# expires: in a comment\nexceptions:\n  - %s}\n", [entry]))
	every content in [
		sprintf("exceptions:\n  - %s, expires: 2027-02-01}\n", [entry]),
		sprintf("exceptions:\n  - %s}\nexceptions: []\n", [entry]),
		sprintf("exceptions: []\n\"exceptions\":\n  - %s}\n", [entry]),
	] {
		msgs := exceptions.deny with input as raw(content)
		some m in msgs
		contains(m, "remove the duplicate key")
	}
}

test_compact_flow_style_is_read_the_same if {
	entry := `{"id":"a","kind":"gap","owner":"@a","controls":["backups"],"created":"2026-12-17","expires":"2027-01-31","reason":"why"`
	count(exceptions.deny) == 0 with input as raw(`{"exceptions":[]}`)
	count(exceptions.deny) == 0 with input as raw(sprintf(`{"exceptions":[%s}]}`, [entry]))
	msgs := exceptions.deny with input as raw(sprintf(`{"exceptions":[%s,"expires":"2027-02-01"}]}`, [entry]))
	some m in msgs
	contains(m, "`expires:` is written 2 times but read 1 times")
}

emulator_gap := object.union(good, {
	"kind": "emulator-gap", "emulator": "floci", "component": "aws/x", "address": "x.y",
	"attribute": "z", "issue": "https://github.com/floci-io/floci/issues/1",
})

test_emulator_gap_passes if count(exceptions.deny) == 0 with input as doc([emulator_gap])

test_emulator_gap_needs_its_fields if {
	every field in ["emulator", "component", "address", "attribute"] {
		msgs := exceptions.deny with input as doc([object.remove(emulator_gap, [field])])
		some m in msgs
		contains(m, field)
	}
}

test_emulator_gap_issue_is_an_issue_url if {
	every url in ["", "floci-io/floci#1", "https://github.com/floci-io/floci/pull/1", "https://example.com/issues/1"] {
		msgs := exceptions.deny with input as doc([object.union(emulator_gap, {"issue": url})])
		some m in msgs
		contains(m, "issue must be the upstream GitHub issue's URL")
	}
	msgs := exceptions.deny with input as doc([object.remove(emulator_gap, ["issue"])])
	some m in msgs
	contains(m, "issue must be")
}
