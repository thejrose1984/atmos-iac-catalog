package ci.drift_test

import data.ci.drift
import rego.v1

update(before, after) := {"address": "aws_kms_key.state", "change": {"actions": ["update"], "before": before, "after": after, "after_unknown": {}}}

noop := {"address": "aws_s3_bucket.state", "change": {"actions": ["no-op"], "before": {"a": 1}, "after": {"a": 1}}}

doc(changes, exceptions) := {
	"component": "aws/tfstate-backend",
	"today": "2026-12-18",
	"plan": {"format_version": "1.2", "planned_values": {}, "resource_changes": changes},
	"exceptions": exceptions,
}

gap := {"kind": "emulator-gap", "component": "aws/tfstate-backend", "address": "aws_kms_key.state", "attribute": "rotation_period_in_days", "expires": "2027-03-31"}

drifted := update({"rotation_period_in_days": 0, "tags": {}}, {"rotation_period_in_days": 365, "tags": {}})

one_failure(d, text) if {
	msgs := drift.deny with input as d
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

test_no_changes_pass if count(drift.deny) == 0 with input as doc([noop], [])

test_drift_fails if one_failure(doc([noop, drifted], []), "changes rotation_period_in_days")

test_gap_excuses_only_its_attribute if {
	count(drift.deny) == 0 with input as doc([drifted], [gap])
	both := update({"rotation_period_in_days": 0, "description": "a"}, {"rotation_period_in_days": 365, "description": "b"})
	one_failure(doc([both], [gap]), "changes description;")
}

test_gap_must_match if {
	every change in [{"component": "aws/eks"}, {"address": "aws_kms_key.other"}, {"expires": "2026-12-18"}, {"kind": "gap"}] {
		one_failure(doc([drifted], [object.union(gap, change)]), "rotation_period_in_days")
	}
}

test_unknown_after_apply_counts if {
	unknown := {"address": "aws_kms_key.state", "change": {"actions": ["update"], "before": {"arn": "x"}, "after": {"arn": null}, "after_unknown": {"tags_all": {"a": true}}}}
	msgs := drift.deny with input as doc([unknown], [])
	some m in msgs
	contains(m, "tags_all")
}

test_create_or_replace_fails if {
	one_failure(doc([{"address": "x.y", "change": {"actions": ["create"]}}], [gap]), "would create it")
	one_failure(doc([{"address": "x.y", "change": {"actions": ["delete", "create"]}}], [gap]), "would delete and create it")
}

test_reads_are_fine if count(drift.deny) == 0 with input as doc([{"address": "data.x.y", "change": {"actions": ["read"]}}], [])

test_unusable_plan_fails if one_failure({"plan": {}, "exceptions": []}, "nothing was checked")

test_known_values_in_after_unknown_do_not_count if {
	same := {"address": "x.y", "change": {"actions": ["update"], "before": {"tags": {}}, "after": {"tags": {}}, "after_unknown": {"tags": {"a": false}, "rules": [false]}}}
	count(drift.deny) == 0 with input as doc([same], [])
}

test_errored_or_partial_plans_fail if {
	every plan in [
		{"format_version": "1.2", "planned_values": {}, "errored": true},
		{"format_version": "1.2"},
		{"planned_values": {}},
	] {
		one_failure({"plan": plan, "exceptions": []}, "nothing was checked")
	}
}
