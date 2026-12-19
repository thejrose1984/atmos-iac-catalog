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
	one_failure(object.union(doc([replace(changes, "aws_kms_key.state", {"enable_key_rotation": false})[0]], config), {"component": "aws/eks"}), "enable_key_rotation")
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

# Versioning, force_destroy and the exemption from the endpoint policy are the
# state bucket's only; encryption and the public access block are every bucket's.
test_rules_for_other_buckets if {
	msgs := aws.deny with input as object.union(doc([key, bucket], []), {"component": "aws/network"})
	count(msgs) == 3
	every text in ["aws:kms", "public_access_block", "aws:VpceAccount"] {
		some m in msgs
		contains(m, text)
	}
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

# --- aws/network -------------------------------------------------------------

ref(address, type, argument, target) := {"address": address, "type": type, "expressions": {argument: {"references": [sprintf("%s.id", [target]), target]}}}

endpoint_statement := {
	"Effect": "Deny", "Principal": "*",
	"Action": ["s3:GetObject*", "s3:PutObject*", "s3:DeleteObject*"],
	"Resource": "arn:aws:s3:::b/*",
	"Condition": {"StringNotEquals": {"aws:VpceAccount": "123456789012"}, "Bool": {"aws:PrincipalIsAWSService": "false"}},
}

bucket_policy(statement) := rc("aws_s3_bucket_policy.state", "aws_s3_bucket_policy", {"policy": json.marshal({"Statement": [{"Effect": "Allow"}, statement]})})

subnet(zone) := rc(sprintf("aws_subnet.node[\"%s\"]", [zone]), "aws_subnet", {"availability_zone": zone, "map_public_ip_on_launch": false, "tags": {"kubernetes.io/role/internal-elb": "1"}})

nat(zone) := rc(sprintf("aws_nat_gateway.this[\"%s\"]", [zone]), "aws_nat_gateway", {"connectivity_type": "public"})

eip(zone) := rc(sprintf("aws_eip.nat[\"%s\"]", [zone]), "aws_eip", {"domain": "vpc"})

net_changes := array.concat(
	[
		key, bucket, sse, pab, bucket_policy(endpoint_statement),
		rc("aws_vpc.this", "aws_vpc", {"cidr_block": "10.0.0.0/16"}),
		rc("aws_default_security_group.this", "aws_default_security_group", {"ingress": [], "egress": []}),
		rc("aws_flow_log.this", "aws_flow_log", {"traffic_type": "ALL", "log_destination_type": "s3"}),
	],
	[r | some zone in ["a", "b", "c"]; some r in [subnet(zone), nat(zone), eip(zone)]],
)

net_config := array.concat(config, [
	attach("aws_s3_bucket_policy.state", "aws_s3_bucket_policy", "aws_s3_bucket.state"),
	ref("aws_default_security_group.this", "aws_default_security_group", "vpc_id", "aws_vpc.this"),
	ref("aws_flow_log.this", "aws_flow_log", "vpc_id", "aws_vpc.this"),
	ref("aws_nat_gateway.this", "aws_nat_gateway", "allocation_id", "aws_eip.nat"),
])

net(list) := object.union(doc(list, net_config), {"component": "aws/network"})

without(list, address) := [r | some r in list; r.address != address]

test_good_network_passes if count(aws.deny) == 0 with input as net(net_changes)

test_default_security_group_locked if {
	one_failure(net(without(net_changes, "aws_default_security_group.this")), "aws_default_security_group")
	one_failure(net(replace(net_changes, "aws_default_security_group.this", {"ingress": [{"from_port": 0}]})), "aws_default_security_group")
	one_failure(net(replace(net_changes, "aws_default_security_group.this", {"egress": [{"from_port": 0}]})), "aws_default_security_group")

	# Rules left out of the code are unknown in the plan, so absent from `after`.
	unknown := array.concat(without(net_changes, "aws_default_security_group.this"), [rc("aws_default_security_group.this", "aws_default_security_group", {})])
	one_failure(net(unknown), "aws_default_security_group")
}

test_flow_log_covers_all_traffic if {
	one_failure(net(without(net_changes, "aws_flow_log.this")), "aws_flow_log")
	one_failure(net(replace(net_changes, "aws_flow_log.this", {"traffic_type": "REJECT"})), "aws_flow_log")
	one_failure(net(replace(net_changes, "aws_flow_log.this", {"log_destination_type": "cloud-watch-logs"})), "aws_flow_log")
}

# A lock or flow log on some other VPC doesn't count for this one.
test_network_settings_must_reference_the_vpc if {
	other := [object.union(c, {"expressions": {"vpc_id": {"references": ["aws_vpc.other.id", "aws_vpc.other"]}}}) | some c in net_config; c.type in {"aws_default_security_group", "aws_flow_log"}]
	rest := [c | some c in net_config; not c.type in {"aws_default_security_group", "aws_flow_log"}]
	msgs := aws.deny with input as object.union(doc(net_changes, array.concat(rest, other)), {"component": "aws/network"})
	count(msgs) == 2
}

test_subnets_are_private if {
	one_failure(net(replace(net_changes, `aws_subnet.node["a"]`, {"map_public_ip_on_launch": true})), "map_public_ip_on_launch")
	one_failure(net(replace(net_changes, `aws_subnet.node["a"]`, {"tags": {"kubernetes.io/role/elb": "1"}})), "kubernetes.io/role/elb")
	one_failure(net(replace(net_changes, `aws_subnet.node["a"]`, {"tags_all": {"kubernetes.io/role/elb": ""}})), "kubernetes.io/role/elb")
	one_failure(net(array.concat(net_changes, [rc("aws_ec2_tag.x", "aws_ec2_tag", {"key": "kubernetes.io/role/elb"})])), "kubernetes.io/role/elb")
	count(aws.deny) == 0 with input as net(replace(net_changes, `aws_subnet.node["a"]`, {"tags": null}))
}

test_public_addresses_only_for_nat if {
	one_failure(net(array.concat(net_changes, [rc("aws_eip.bastion", "aws_eip", {"domain": "vpc"})])), "aws_eip.bastion")
	one_failure(net(array.concat(net_changes, [rc("aws_eip_association.x", "aws_eip_association", {})])), "aws_eip_association.x")
	one_failure(net(replace(net_changes, `aws_eip.nat["a"]`, {"instance": "i-1"})), "public address")
}

test_one_nat_gateway_per_zone if {
	one_failure(net(without(net_changes, `aws_nat_gateway.this["b"]`)), "2 NAT gateways for 3 zones")

	# With the adopter's next hop there is none.
	count(aws.deny) == 0 with input as net([r | some r in net_changes; not r.type in {"aws_nat_gateway", "aws_eip"}])
}

# A zone unknown at plan time is absent from `after`; it can't go uncounted.
test_unknown_zone_fails if {
	blind := array.concat(net_changes, [rc("aws_subnet.x", "aws_subnet", {"map_public_ip_on_launch": false})])
	one_failure(net(blind), "aws_subnet.x: set availability_zone")
}

with_policy(statement) := net(array.concat(without(net_changes, "aws_s3_bucket_policy.state"), [bucket_policy(statement)]))

condition(c) := object.union(object.remove(endpoint_statement, ["Condition"]), {"Condition": c})

test_endpoint_policy_accepts_equivalents if {
	every s in [
		object.union(endpoint_statement, {"Action": "s3:*", "Principal": {"AWS": "*"}, "Resource": ["arn:aws:s3:::b", "arn:aws:s3:::b/*"]}),
		condition({"StringNotEquals": {"aws:VpceAccount": ["123456789012"]}, "Bool": {"aws:PrincipalIsAWSService": false}}),
		object.union(endpoint_statement, {"Condition": {"ArnNotEquals": {"aws:PrincipalArn": ["arn:aws:iam::123456789012:role/break-glass"]}}}),
	] {
		count(aws.deny) == 0 with input as with_policy(s)
	}
}

test_endpoint_policy_gaps_fail if {
	every s in [
		object.union(endpoint_statement, {"Effect": "Allow"}),
		object.union(endpoint_statement, {"Principal": {"AWS": "arn:aws:iam::123456789012:role/x"}}),
		object.union(endpoint_statement, {"Action": ["s3:GetObject*"]}),
		object.union(endpoint_statement, {"Resource": "arn:aws:s3:::b/public/*"}),
		object.union(endpoint_statement, {"Resource": "arn:aws:s3:::b"}),
		condition({"StringNotEquals": {"aws:VpceAccount": "123456789012"}}),
		condition({"Bool": {"aws:PrincipalIsAWSService": "false"}}),
		condition({"StringNotEquals": {"aws:VpceAccount": "*"}, "Bool": {"aws:PrincipalIsAWSService": "false"}}),
		condition({"StringNotEquals": {"aws:VpceAccount": ["123456789012", "210987654321"]}, "Bool": {"aws:PrincipalIsAWSService": "false"}}),
		condition({"StringNotEquals": {"aws:VpceAccount": "123456789012"}, "Bool": {"aws:PrincipalIsAWSService": "true"}}),
		object.union(endpoint_statement, {"Condition": {"IpAddress": {"aws:SourceIp": "10.0.0.0/8"}}}),
		object.union(endpoint_statement, {"Condition": {"StringNotEquals": {"aws:PrincipalTag/team": "x"}}}),
		object.union(endpoint_statement, {"Condition": {"ArnNotEquals": {"aws:PrincipalArn": "arn:aws:iam::123456789012:role/*"}}}),
	] {
		one_failure(with_policy(s), "aws:VpceAccount")
	}
}

# Unknown at plan time (so absent), or not JSON: a deny, never an error.
test_unreadable_policy_fails if {
	every after in [{}, {"policy": null}, {"policy": "not json"}, {"policy": "{}"}] {
		list := array.concat(without(net_changes, "aws_s3_bucket_policy.state"), [rc("aws_s3_bucket_policy.state", "aws_s3_bucket_policy", after)])
		one_failure(net(list), "aws:VpceAccount")
	}
}
