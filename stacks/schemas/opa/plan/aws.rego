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
# title: Buckets are encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, bucket-encryption, state-protection]
#   clouds: [aws]
deny contains msg if {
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
# title: Buckets block public access
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	some b in buckets
	not blocked(b)
	msg := sprintf("%s: needs an aws_s3_bucket_public_access_block with all four settings true (D14)", [b.address])
}

# METADATA
# title: Bucket objects are reachable only through the account's VPC endpoints
# description: >-
#   Not the state bucket: it exists before any network, and gets the policy on
#   a second apply (D14).
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	not state_component
	some b in buckets
	not endpoint_only(b)
	msg := sprintf("%s: needs an aws_s3_bucket_policy, known at plan time, that denies object requests whose aws:VpceAccount isn't this account, except from AWS services (aws:PrincipalIsAWSService) and listed principals (D14)", [b.address])
}

endpoint_only(bucket) if {
	some a in attached("aws_s3_bucket_policy", config_address(bucket))
	insts := instances(a)
	count(insts) > 0
	every rc in insts {
		denies_outside_endpoints(rc.change.after)
	}
}

denies_outside_endpoints(after) if {
	json.is_valid(after.policy)
	some s in as_list(json.unmarshal(after.policy).Statement)
	s.Effect == "Deny"
	s.Principal in ["*", {"AWS": "*"}]
	covers_objects(s)
	endpoint_condition(s.Condition)
}

covers_objects(s) if {
	some resource in as_list(s.Resource)
	regex.match(`^arn:aws[a-z-]*:s3:::[^/*?]+/\*$`, resource)
	actions := {a | some a in as_list(s.Action)}
	every needed in ["s3:GetObject*", "s3:PutObject*", "s3:DeleteObject*"] {
		count(actions & {"*", "s3:*", needed}) > 0
	}
}

# Exactly the condition and its exemptions: conditions are ANDed, so any other
# one would narrow what is denied.
endpoint_condition(c) if {
	object.keys(c) - {"ArnNotEquals"} == {"StringNotEquals", "Bool"}
	object.keys(c.StringNotEquals) == {"aws:VpceAccount"}
	accounts := as_list(c.StringNotEquals["aws:VpceAccount"])
	count(accounts) == 1
	regex.match(`^[0-9]{12}$`, accounts[0])
	object.keys(c.Bool) == {"aws:PrincipalIsAWSService"}
	as_list(c.Bool["aws:PrincipalIsAWSService"]) in [["false"], [false]]
	listed_principals(object.get(c, "ArnNotEquals", {"aws:PrincipalArn": []}))
}

listed_principals(operands) if {
	object.keys(operands) == {"aws:PrincipalArn"}
	every arn in as_list(operands["aws:PrincipalArn"]) {
		regex.match(`^arn:aws[a-z-]*:iam::[0-9]{12}:(role|user)/[^*?]+$`, arn)
	}
}

as_list(x) := x if is_array(x)

as_list(x) := [x] if not is_array(x)

vpcs contains rc if {
	some rc in kept
	rc.type == "aws_vpc"
}

# Addresses of the `type` resources whose `argument` refers to the resource at
# `address` in the configuration.
referring(type, argument, address) := {r.address |
	some r in config_resources
	r.type == type
	some ref in object.get(r, ["expressions", argument, "references"], [])
	ref in {address, sprintf("%s.id", [address])}
}

# METADATA
# title: The default security group allows nothing
# custom:
#   controls: [CC6.6, network-isolation]
#   clouds: [aws]
deny contains msg if {
	some vpc in vpcs
	not default_group_locked(vpc)
	msg := sprintf("%s: needs an aws_default_security_group with ingress = [] and egress = [] (D2)", [vpc.address])
}

default_group_locked(vpc) if {
	some a in referring("aws_default_security_group", "vpc_id", config_address(vpc))
	insts := instances(a)
	count(insts) > 0
	every rc in insts {
		rc.change.after.ingress == []
		rc.change.after.egress == []
	}
}

# METADATA
# title: All VPC traffic is logged to a bucket
# custom:
#   controls: [CC7.2, network-flow-logs]
#   clouds: [aws]
deny contains msg if {
	some vpc in vpcs
	not logged(vpc)
	msg := sprintf("%s: needs an aws_flow_log with traffic_type ALL and log_destination_type s3 (D2, D11)", [vpc.address])
}

logged(vpc) if {
	some a in referring("aws_flow_log", "vpc_id", config_address(vpc))
	insts := instances(a)
	count(insts) > 0
	every rc in insts {
		rc.change.after.traffic_type == "ALL"
		rc.change.after.log_destination_type == "s3"
	}
}

# METADATA
# title: Subnets hand out no public addresses
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type == "aws_subnet"
	not rc.change.after.map_public_ip_on_launch == false
	msg := sprintf("%s: map_public_ip_on_launch must be false (D14)", [rc.address])
}

public_lb_tag := "kubernetes.io/role/elb"

# METADATA
# title: No subnet is marked for internet-facing load balancers
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	marks_public_lb(rc)
	msg := sprintf("%s: remove the %s tag, which marks subnets for internet-facing load balancers (D14)", [rc.address, public_lb_tag])
}

marks_public_lb(rc) if {
	rc.type == "aws_subnet"
	some field in ["tags", "tags_all"]
	tags := object.get(rc.change.after, field, null)
	is_object(tags)
	public_lb_tag in object.keys(tags)
}

marks_public_lb(rc) if {
	rc.type == "aws_ec2_tag"
	rc.change.after.key == public_lb_tag
}

# METADATA
# title: Only NAT gateways have public addresses
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type in {"aws_eip", "aws_eip_association"}
	not nat_address(rc)
	msg := sprintf("%s: a public address may only be an aws_nat_gateway's allocation_id (D14)", [rc.address])
}

nat_address(rc) if {
	rc.type == "aws_eip"
	every field in ["instance", "network_interface"] {
		object.get(rc.change.after, field, null) == null
	}
	count(referring("aws_nat_gateway", "allocation_id", config_address(rc))) > 0
}

nat_gateways contains rc if {
	some rc in kept
	rc.type == "aws_nat_gateway"
}

# METADATA
# title: The plan says which zone each subnet is in
# custom:
#   controls: [A1.2, zone-redundancy]
#   clouds: [aws]
deny contains msg if {
	count(nat_gateways) > 0
	some rc in kept
	rc.type == "aws_subnet"
	not is_string(object.get(rc.change.after, "availability_zone", null))
	msg := sprintf("%s: set availability_zone to a value known at plan time, so the NAT gateways can be checked against the zones (D11)", [rc.address])
}

subnet_zones contains rc.change.after.availability_zone if {
	some rc in kept
	rc.type == "aws_subnet"
}

# METADATA
# title: Every zone has its own NAT gateway
# custom:
#   controls: [A1.2, zone-redundancy]
#   clouds: [aws]
deny contains msg if {
	count(nat_gateways) > 0
	count(nat_gateways) < count(subnet_zones)
	msg := sprintf("%d NAT gateways for %d zones: each zone needs its own, or losing one zone cuts off the others (D11)", [count(nat_gateways), count(subnet_zones)])
}
