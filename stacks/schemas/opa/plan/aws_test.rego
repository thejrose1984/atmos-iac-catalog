package plan.aws_test

import data.plan.aws
import rego.v1

rc(address, type, after) := {"address": address, "mode": "managed", "type": type, "change": {"actions": ["create"], "after": after, "after_unknown": {}}}

attach(address, type, bucket_ref) := {"address": address, "type": type, "expressions": {"bucket": {"references": [sprintf("%s.id", [bucket_ref]), bucket_ref]}}}

key := rc("aws_kms_key.state", "aws_kms_key", {"enable_key_rotation": true, "rotation_period_in_days": 365, "deletion_window_in_days": 30})

bucket := rc("aws_s3_bucket.state", "aws_s3_bucket", {"bucket": "b", "force_destroy": false})

versioning := rc("aws_s3_bucket_versioning.state", "aws_s3_bucket_versioning", {"versioning_configuration": [{"status": "Enabled"}]})

sse_after := {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "aws:kms", "kms_master_key_id": null}]}]}

# The key is created in the same plan, so its ARN is known only after the apply.
sse := {
	"address": "aws_s3_bucket_server_side_encryption_configuration.state",
	"mode": "managed",
	"type": "aws_s3_bucket_server_side_encryption_configuration",
	"change": {"actions": ["create"], "after": sse_after, "after_unknown": {"rule": [{"apply_server_side_encryption_by_default": [{"kms_master_key_id": true}]}]}},
}

pab := rc("aws_s3_bucket_public_access_block.state", "aws_s3_bucket_public_access_block", {
	"block_public_acls": true, "block_public_policy": true,
	"ignore_public_acls": true, "restrict_public_buckets": true,
})

config := [
	attach("aws_s3_bucket_versioning.state", "aws_s3_bucket_versioning", "aws_s3_bucket.state"),
	attach("aws_s3_bucket_server_side_encryption_configuration.state", "aws_s3_bucket_server_side_encryption_configuration", "aws_s3_bucket.state"),
	attach("aws_s3_bucket_public_access_block.state", "aws_s3_bucket_public_access_block", "aws_s3_bucket.state"),
]

doc(changes, cfg) := {"component": "aws/tfstate-backend", "plan": {"resource_changes": changes, "configuration": {"root_module": {"resources": cfg}}}}

good := doc([key, bucket, versioning, sse, pab], config)

replace(list, address, change) := [x | some r in list; x := pick(r, address, change)]

pick(r, address, change) := object.union(r, {"change": object.union(r.change, {"after": object.union(r.change.after, change)})}) if r.address == address

pick(r, address, _) := r if r.address != address

one_failure(d, text) if {
	msgs := aws.deny with input as d
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

changes := [key, bucket, versioning, sse, pab]

test_good_plan_passes if count(aws.deny) == 0 with input as good

test_key_settings if {
	one_failure(doc(replace(changes, "aws_kms_key.state", {"enable_key_rotation": false}), config), "enable_key_rotation")
	one_failure(doc(replace(changes, "aws_kms_key.state", {"rotation_period_in_days": null}), config), "rotation_period_in_days")
	one_failure(doc(replace(changes, "aws_kms_key.state", {"deletion_window_in_days": 7}), config), "deletion_window_in_days must be 30")
	count(aws.deny) == 0 with input as doc(replace(changes, "aws_kms_key.state", {"deletion_window_in_days": null}), config)
}

test_key_rules_apply_to_every_component if {
	one_failure(object.union(doc(replace(changes, "aws_kms_key.state", {"enable_key_rotation": false}), config), {"component": "aws/eks"}), "enable_key_rotation")
}

test_bucket_settings if {
	one_failure(doc(replace(changes, "aws_s3_bucket_versioning.state", {"versioning_configuration": [{"status": "Suspended"}]}), config), "versioning")
	one_failure(doc(replace(changes, "aws_s3_bucket_server_side_encryption_configuration.state", {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "AES256"}]}]}), config), "aws:kms")
	one_failure(doc(replace(changes, "aws_s3_bucket.state", {"force_destroy": true}), config), "force_destroy")
	one_failure(doc(replace(changes, "aws_s3_bucket_public_access_block.state", {"restrict_public_buckets": false}), config), "public_access_block")
}

# Without the unknown marker, kms_master_key_id: null means the AWS-managed key.
test_aws_managed_key_fails if {
	plain := object.union(object.remove(sse, ["change"]), {"change": {"actions": ["create"], "after": sse_after, "after_unknown": {}}})
	one_failure(doc([key, bucket, versioning, plain, pab], config), "aws:kms")
}

test_named_key_passes if {
	named := rc(sse.address, sse.type, {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "aws:kms", "kms_master_key_id": "arn:aws:kms:us-east-1:1:key/x"}]}]})
	count(aws.deny) == 0 with input as doc([key, bucket, versioning, named, pab], config)
}

# Settings that exist but aren't attached to this bucket don't count.
test_settings_must_reference_the_bucket if {
	other := [attach(c.address, c.type, "aws_s3_bucket.other") | some c in config]
	msgs := aws.deny with input as doc(changes, other)
	count(msgs) == 3
}

test_missing_settings_fail if {
	msgs := aws.deny with input as doc([key, bucket], [])
	count(msgs) == 3
}

test_bucket_rules_only_for_the_state_component if {
	count(aws.deny) == 0 with input as object.union(doc([key, bucket], []), {"component": "aws/network"})
}

test_counted_bucket_matches if {
	counted := object.union(bucket, {"address": "aws_s3_bucket.state[0]"})
	settings := [object.union(c, {"address": sprintf("%s[0]", [c.address])}) | some c in [versioning, sse, pab]]
	count(aws.deny) == 0 with input as doc(array.concat([key, counted], settings), config)
}

# Two instances of each settings resource: every one must pass, and a
# failing one is a deny, not an evaluation error.
twice(r) := [object.union(r, {"address": sprintf("%s[%d]", [r.address, i])}) | some i in [0, 1]]

test_every_instance_of_a_setting_counts if {
	counted := object.union(bucket, {"address": "aws_s3_bucket.state[0]"})
	settings := [x | some c in [versioning, sse, pab]; some x in twice(c)]
	all := array.concat([key, counted], settings)
	count(aws.deny) == 0 with input as doc(all, config)
	one_failure(doc(replace(all, "aws_s3_bucket_versioning.state[1]", {"versioning_configuration": [{"status": "Suspended"}]}), config), "versioning")
	one_failure(doc(replace(all, "aws_s3_bucket_server_side_encryption_configuration.state[1]", {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "AES256"}]}]}), config), "aws:kms")
	one_failure(doc(replace(all, "aws_s3_bucket_public_access_block.state[1]", {"block_public_acls": false}), config), "public_access_block")
}

test_replica_and_external_keys_keep_the_window if {
	every type in ["aws_kms_replica_key", "aws_kms_external_key"] {
		one_failure(doc([rc("x.y", type, {"deletion_window_in_days": 7})], []), "deletion_window_in_days must be 30")
		count(aws.deny) == 0 with input as doc([rc("x.y", type, {"deletion_window_in_days": 30})], [])
	}
	count(aws.deny) == 0 with input as doc([rc("x.y", "aws_secretsmanager_secret", {"deletion_window_in_days": 7})], [])
}

# Floci reads the period back as 0, which is no rotation period at all.
test_rotation_period_must_be_positive if {
	every period in [0, "365"] {
		one_failure(doc(replace(changes, "aws_kms_key.state", {"rotation_period_in_days": period}), config), "rotation_period_in_days")
	}
}

test_data_sources_and_deletions_are_skipped if {
	data_key := object.union(rc("data.aws_kms_key.x", "aws_kms_key", {"enable_key_rotation": false}), {"mode": "data"})
	deleted := object.union(rc("aws_kms_key.old", "aws_kms_key", {}), {"change": {"actions": ["delete"], "after": null}})
	count(aws.deny) == 0 with input as doc([data_key, deleted], [])
}

test_empty_key_id_is_not_a_customer_key if {
	every id in ["", "  ", 7] {
		blank := rc(sse.address, sse.type, {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "aws:kms", "kms_master_key_id": id}]}]})
		one_failure(doc([key, bucket, versioning, blank, pab], config), "aws:kms")
	}
}
