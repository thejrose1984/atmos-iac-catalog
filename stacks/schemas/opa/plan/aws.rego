# AWS plan rules (ADR 0001, D2, D14, D17). Read the plan as JSON (`<engine>
# show -json`). Input: the same as plan/secrets.rego.
#
# A bucket's settings live in resources of their own (versioning, encryption,
# public access block); they're matched to the bucket through the plan's
# configuration, by the references in their `bucket` argument. Only the root
# module is read: catalog components call no modules (D2), and a bucket whose
# settings can't be matched fails.
package plan.aws

import rego.v1

resource_changes := object.get(input.plan, "resource_changes", [])

kept contains rc if {
	some rc in resource_changes
	rc.mode == "managed"
	is_object(object.get(rc.change, "after", null))
}

by_address[rc.address] := rc if some rc in kept

config_resources := object.get(input.plan, ["configuration", "root_module", "resources"], [])

# Addresses of the `type` resources whose `bucket` refers to the bucket at
# `address`, as `aws_s3_bucket.x`, `.id` or `.bucket`.
attached(type, address) := {r.address |
	some r in config_resources
	r.type == type
	some ref in object.get(r, ["expressions", "bucket", "references"], [])
	ref in {address, sprintf("%s.id", [address]), sprintf("%s.bucket", [address])}
}

# Every instance of `address` (count/for_each resources plan as `x[0]`, `x["a"]`).
instances(address) := {rc |
	some rc in kept
	rc.address == address
} | {rc |
	some rc in kept
	startswith(rc.address, sprintf("%s[", [address]))
}

state_component if input.component == "aws/tfstate-backend"

buckets contains rc if {
	some rc in kept
	rc.type == "aws_s3_bucket"
}

# The config address of a bucket instance: `aws_s3_bucket.x[0]` -> `aws_s3_bucket.x`.
config_address(rc) := regex.replace(rc.address, `\[[^\]]*\]$`, "")

# A bucket's setting holds when some resource attached to it holds it in every
# instance. A count/for_each settings resource can't be paired with one bucket
# instance, so each of its instances must pass.
versioned(bucket) if {
	some a in attached("aws_s3_bucket_versioning", config_address(bucket))
	insts := instances(a)
	count(insts) > 0
	every rc in insts {
		versioning_on(rc.change.after)
	}
}

versioning_on(after) if {
	some c in after.versioning_configuration
	c.status == "Enabled"
}

encrypted(bucket) if {
	some a in attached("aws_s3_bucket_server_side_encryption_configuration", config_address(bucket))
	insts := instances(a)
	count(insts) > 0
	every rc in insts {
		kms_default(rc.change)
	}
}

kms_default(change) if {
	some i, rule in change.after.rule
	some j, d in rule.apply_server_side_encryption_by_default
	d.sse_algorithm in {"aws:kms", "aws:kms:dsse"}
	customer_key(d, object.get(change, ["after_unknown", "rule", i, "apply_server_side_encryption_by_default", j, "kms_master_key_id"], false))
}

# A key named now, or one known only after the apply (a key the plan creates).
customer_key(d, _) if {
	is_string(d.kms_master_key_id)
	trim_space(d.kms_master_key_id) != ""
}

customer_key(_, true)

blocked(bucket) if {
	some a in attached("aws_s3_bucket_public_access_block", config_address(bucket))
	insts := instances(a)
	count(insts) > 0
	every rc in insts {
		every field in ["block_public_acls", "block_public_policy", "ignore_public_acls", "restrict_public_buckets"] {
			rc.change.after[field] == true
		}
	}
}

# METADATA
# title: KMS keys rotate automatically
# custom:
#   controls: [CC6.1, key-rotation]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type == "aws_kms_key"
	not rotates(rc.change.after)
	msg := sprintf("%s: set enable_key_rotation = true and rotation_period_in_days to kms_rotation_days (D17)", [rc.address])
}

rotates(after) if {
	after.enable_key_rotation == true
	is_number(after.rotation_period_in_days)
	after.rotation_period_in_days > 0
}

# Every kind of KMS key has a deletion window; only aws_kms_key rotates itself
# (a replica follows its primary, and imported key material can't rotate).
kms_keys := {"aws_kms_key", "aws_kms_replica_key", "aws_kms_external_key"}

# METADATA
# title: KMS keys keep the 30-day deletion window
# custom:
#   controls: [CC6.1, A1.2, key-recovery]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type in kms_keys
	window := object.get(rc.change.after, "deletion_window_in_days", null)
	not window in {null, 30}
	msg := sprintf("%s: deletion_window_in_days must be 30, the longest AWS allows (D17)", [rc.address])
}

# METADATA
# title: State buckets are versioned
# custom:
#   controls: [CC6.1, A1.2, state-protection]
#   clouds: [aws]
deny contains msg if {
	state_component
	some b in buckets
	not versioned(b)
	msg := sprintf("%s: needs an aws_s3_bucket_versioning with status Enabled (D2, D12)", [b.address])
}

# METADATA
# title: State buckets are encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, state-protection]
#   clouds: [aws]
deny contains msg if {
	state_component
	some b in buckets
	not encrypted(b)
	msg := sprintf("%s: needs default encryption with aws:kms and a customer-managed kms_master_key_id (D2, D17)", [b.address])
}

# METADATA
# title: State buckets can't be deleted with their state
# custom:
#   controls: [A1.2, state-protection]
#   clouds: [aws]
deny contains msg if {
	state_component
	some b in buckets
	not b.change.after.force_destroy == false
	msg := sprintf("%s: force_destroy must be false; the backend is destroyed last, by hand (D12)", [b.address])
}

# METADATA
# title: State buckets block public access
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	state_component
	some b in buckets
	not blocked(b)
	msg := sprintf("%s: needs an aws_s3_bucket_public_access_block with all four settings true (D14)", [b.address])
}
