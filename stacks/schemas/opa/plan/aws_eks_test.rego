package plan.aws_eks_test

import data.plan.aws_eks
import rego.v1

rc(address, type, after) := {"address": address, "mode": "managed", "type": type, "change": {"actions": ["create"], "after": after, "after_unknown": {}}}

good_after := {
	"name": "c",
	"vpc_config": [{"endpoint_public_access": false, "endpoint_private_access": true}],
	"compute_config": [{"enabled": true, "node_pools": null, "node_role_arn": null}],
	"kubernetes_network_config": [{"elastic_load_balancing": [{"enabled": true}]}],
	"storage_config": [{"block_storage": [{"enabled": true}]}],
	"encryption_config": [{"provider": [{}], "resources": ["secrets"]}],
	"access_config": [{"authentication_mode": "API", "bootstrap_cluster_creator_admin_permissions": false}],
	"deletion_protection": true,
	"enabled_cluster_log_types": ["api", "audit", "authenticator"],
}

# The key is created in the same plan.
unknown := {"encryption_config": [{"provider": [{"key_arn": true}], "resources": [false]}]}

cluster(change) := {"address": "aws_eks_cluster.this", "mode": "managed", "type": "aws_eks_cluster", "change": {"actions": ["create"], "after": object.union(good_after, change), "after_unknown": unknown}}

break_glass := "arn:aws:iam::123456789012:role/break-glass"

deployer := "arn:aws:iam::123456789012:role/deploy"

destination := "arn:aws:logs:us-west-2:210987654321:destination:audit"

group := rc("aws_cloudwatch_log_group.this", "aws_cloudwatch_log_group", {"name": "/aws/eks/c/cluster", "retention_in_days": 365})

export := rc("aws_cloudwatch_log_subscription_filter.this", "aws_cloudwatch_log_subscription_filter", {"log_group_name": "/aws/eks/c/cluster", "destination_arn": destination, "filter_pattern": ""})

association(principal, policy, type) := rc("aws_eks_access_policy_association.x", "aws_eks_access_policy_association", {"principal_arn": principal, "policy_arn": sprintf("arn:aws:eks::aws:cluster-access-policy/%s", [policy]), "access_scope": [{"type": type}]})

vars := {"break_glass_group": break_glass, "deploy_principal_arn": deployer, "audit_log_export": destination, "audit_log_retention_days": 365, "deletion_protection": true}

plan(list, change) := {"component": "aws/eks", "plan": {"resource_changes": list, "variables": {name: {"value": value} | some name, value in object.union(vars, change)}}}

passes(d) if count(aws_eks.deny) == 0 with input as d

one_failure(d, text) if {
	msgs := aws_eks.deny with input as d
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

with_cluster(change) := plan([cluster(change), group, export], {})

also(resource) := plan([cluster({}), group, export, resource], {})

test_good_cluster_passes if passes(with_cluster({}))

test_plans_without_a_cluster_pass if passes(plan([], {}))

test_private_endpoint if {
	every vpc in [
		{"endpoint_public_access": true, "endpoint_private_access": true},
		{"endpoint_public_access": false, "endpoint_private_access": false},
		{"endpoint_private_access": true},
	] {
		one_failure(with_cluster({"vpc_config": [vpc]}), "endpoint_public_access")
	}
	one_failure(with_cluster({"vpc_config": []}), "endpoint_public_access")
}

test_auto_mode if {
	every change in [
		{"compute_config": [{"enabled": false}]},
		{"compute_config": []},
		{"kubernetes_network_config": [{"elastic_load_balancing": [{"enabled": false}]}]},
		{"storage_config": []},
	] {
		one_failure(with_cluster(change), "Auto Mode")
	}
}

test_no_other_nodes if {
	one_failure(also(rc("aws_eks_node_group.x", "aws_eks_node_group", {})), "aws_eks_node_group.x")
	one_failure(also(rc("aws_eks_fargate_profile.x", "aws_eks_fargate_profile", {})), "aws_eks_fargate_profile.x")
}

test_no_built_in_pools if {
	one_failure(with_cluster({"compute_config": [{"enabled": true, "node_pools": ["system"]}]}), "node_pools")
	passes(with_cluster({"compute_config": [{"enabled": true, "node_pools": []}]}))
	c := cluster({})
	hidden := object.union(c, {"change": object.union(c.change, {"after_unknown": object.union(unknown, {"compute_config": [{"node_pools": true}]})})})
	one_failure(plan([hidden, group, export], {}), "node_pools")
}

test_secrets_encryption if {
	one_failure(with_cluster({"encryption_config": []}), "encryption_config")
	one_failure(with_cluster({"encryption_config": [{"provider": [{}], "resources": []}]}), "encryption_config")
	named := object.union(cluster({}), {"change": {"actions": ["create"], "after": object.union(good_after, {"encryption_config": [{"provider": [{"key_arn": "arn:aws:kms:us-west-2:1:key/x"}], "resources": ["secrets"]}]}), "after_unknown": {}}})
	passes(plan([named, group, export], {}))
	keyless := rc("aws_eks_cluster.this", "aws_eks_cluster", good_after)
	one_failure(plan([keyless, group, export], {}), "encryption_config")
}

test_access_entries_only if {
	one_failure(with_cluster({"access_config": [{"authentication_mode": "API_AND_CONFIG_MAP", "bootstrap_cluster_creator_admin_permissions": false}]}), "authentication_mode")
	one_failure(with_cluster({"access_config": [{"authentication_mode": "API", "bootstrap_cluster_creator_admin_permissions": true}]}), "authentication_mode")
	one_failure(with_cluster({"access_config": []}), "authentication_mode")
}

test_cluster_wide_access if {
	every principal in [break_glass, deployer] {
		passes(also(association(principal, "AmazonEKSClusterAdminPolicy", "cluster")))
	}
	one_failure(also(association("arn:aws:iam::123456789012:role/dev", "AmazonEKSViewPolicy", "cluster")), "cluster-wide")
	one_failure(also(association("arn:aws:iam::123456789012:role/dev", "AmazonEKSEditPolicy", "namespace")), "declared namespace")
	passes(also(association("arn:aws:iam::123456789012:role/node", "AmazonEKSAutoNodePolicy", "cluster")))

	# An unset input is no match for an empty or unknown principal.
	one_failure(plan([cluster({}), group, export, association("", "AmazonEKSClusterAdminPolicy", "cluster")], {"break_glass_group": ""}), "cluster-wide")
	unnamed := rc("aws_eks_access_policy_association.x", "aws_eks_access_policy_association", {"policy_arn": "p/AmazonEKSClusterAdminPolicy", "access_scope": [{"type": "cluster"}]})
	one_failure(also(unnamed), "cluster-wide")
}

test_no_kubernetes_groups if {
	one_failure(also(rc("aws_eks_access_entry.x", "aws_eks_access_entry", {"kubernetes_groups": ["ops"]})), "kubernetes_groups")
	passes(also(rc("aws_eks_access_entry.x", "aws_eks_access_entry", {"kubernetes_groups": null})))
}

test_deletion_protection if {
	one_failure(with_cluster({"deletion_protection": false}), "deletion_protection")

	# Decommissioning turns the input off in a reviewed change first.
	passes(plan([cluster({"deletion_protection": false}), group, export], {"deletion_protection": false}))
}

test_audit_logs if {
	one_failure(with_cluster({"enabled_cluster_log_types": ["api", "authenticator"]}), "needs audit (")
	one_failure(with_cluster({"enabled_cluster_log_types": []}), "api, audit, authenticator")
}

with_group(change) := plan([cluster({}), object.union(group, {"change": object.union(group.change, {"after": object.union(group.change.after, change)})}), export], {})

test_log_retention if {
	one_failure(plan([cluster({}), export], {}), "aws_cloudwatch_log_group")
	one_failure(with_group({"retention_in_days": 90}), "audit_log_retention_days")
	one_failure(with_group({"name": "/aws/eks/other/cluster"}), "aws_cloudwatch_log_group")
	passes(with_group({"retention_in_days": 0}))
	passes(with_group({"retention_in_days": 400}))
}

test_log_export if {
	one_failure(plan([cluster({}), group], {}), "audit_log_export")
	passes(plan([cluster({}), group], {"audit_log_export": ""}))
	every change in [{"destination_arn": "arn:aws:logs:us-west-2:1:destination:x"}, {"filter_pattern": "ERROR"}, {"log_group_name": "/other"}] {
		narrowed := object.union(export, {"change": object.union(export.change, {"after": object.union(export.change.after, change)})})
		one_failure(plan([cluster({}), group, narrowed], {}), "audit_log_export")
	}
}

test_owner_scope if {
	owner := "arn:aws:iam::123456789012:role/red"
	config := {"namespaces": {"red": {"owner_group": owner}}}
	base := association(owner, "AmazonEKSEditPolicy", "namespace")
	every names in [["red"], ["blue"], ["red", "blue"], ["*"]] {
		after := object.union(base.change.after, {"access_scope": [{"type": "namespace", "namespaces": names}]})
		d := plan([rc(base.address, base.type, after)], config)
		msgs := aws_eks.deny with input as d
		(count(msgs) == 0) == (names == ["red"])
	}
}

namespace_plan(resources) := object.union(base, {"plan": {"prior_state": {"values": {"root_module": {"resources": [
	{"address": "data.aws_partition.current", "values": {"partition": "aws"}},
	{"address": "data.aws_region.current", "values": {"region": "us-east-1"}},
	{"address": "data.aws_caller_identity.current", "values": {"account_id": "123456789012"}},
]}}}}}) if {
	base := plan(resources, {"name": "c", "namespaces": {"red": {"owner_group": "owner"}}, "namespace_secrets_role_names": {"red": "red-eso"}})
}

secret_rc(kind, after) := object.union(rc(sprintf("%s.secrets", [kind]), kind, after), {"name": "secrets", "index": "red"})

test_namespace_secrets if {
	arn := "arn:aws:secretsmanager:us-east-1:123456789012:secret:c/red/*"
	good := {"Effect": "Allow", "Action": ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"], "Resource": arn}
	every change in [{}, {"Resource": replace(arn, "red", "blue")}, {"Resource": replace(arn, "red/", "")}, {"Resource": "*"}, {"Resource": replace(arn, "us-east-1", "us-west-2")}, {"Resource": replace(arn, "123456789012", "210987654321")}, {"Action": ["secretsmanager:*"]}] {
		p := secret_rc("aws_iam_role_policy", {"role": "red-eso", "policy": json.marshal({"Statement": [object.union(good, change)]})})
		msgs := aws_eks.deny with input as namespace_plan([p])
		(count(msgs) == 0) == (change == {})
	}
}

test_namespace_trust if {
	issuer := "oidc.eks.us-east-1.amazonaws.com/id/TEST"
	arn := concat("", ["arn:aws:iam::123456789012:oidc-provider/", issuer])
	c := cluster({"identity": [{"oidc": [{"issuer": concat("", ["https://", issuer])}]}]})
	provider := rc("aws_iam_openid_connect_provider.cluster", "aws_iam_openid_connect_provider", {"arn": arn})
	good := {"Effect": "Allow", "Principal": {"Federated": arn}, "Action": "sts:AssumeRoleWithWebIdentity", "Condition": {"StringEquals": {
		"oidc.eks.us-east-1.amazonaws.com/id/TEST:aud": "sts.amazonaws.com",
		"oidc.eks.us-east-1.amazonaws.com/id/TEST:sub": "system:serviceaccount:red:external-secrets",
	}}}
	doc := json.marshal({"Statement": [good]})
	every policy in [doc, replace(doc, ":red:", ":blue:"), replace(doc, "sts.amazonaws.com", "*"), replace(doc, "StringEquals", "StringLike"), replace(doc, "provider/oidc", "provider/other"), json.marshal({"Statement": [good, good]})] {
		role := secret_rc("aws_iam_role", {"name": "red-eso", "assume_role_policy": policy})
		msgs := aws_eks.deny with input as namespace_plan([c, group, export, provider, role])
		(count(msgs) == 0) == (policy == doc)
	}
}

first_trust := json.marshal({"Statement": [{
	"Effect": "Allow",
	"Principal": {"Federated": "__OIDC_ARN__"},
	"Action": "sts:AssumeRoleWithWebIdentity",
	"Condition": {"StringEquals": {
		"__ISSUER__:aud": "sts.amazonaws.com",
		"__ISSUER__:sub": "system:serviceaccount:red:external-secrets",
	}},
}]})

first_plan := d if {
	role := object.union(secret_rc("aws_iam_role", {"name": "red-eso"}), {"change": {"after_unknown": {"assume_role_policy": true}}})
	provider := object.union(rc("aws_iam_openid_connect_provider.cluster", "aws_iam_openid_connect_provider", {}), {"change": {"after_unknown": {"arn": true}}})
	refs := ["local.secrets_trust", "each.key", "aws_iam_openid_connect_provider.cluster.arn", "local.issuer"]
	d := object.union(namespace_plan([role, provider]), {"plan": {"configuration": {"root_module": {"resources": [{
		"address": "aws_iam_role.secrets",
		"expressions": {"assume_role_policy": {"references": refs}},
	}]}}}})
}

test_first_plan_requires_bound_template if {
	one_failure(first_plan, "IRSA trust")
	every doc in [first_trust, replace(first_trust, ":red:", ":*:"), replace(first_trust, ":red:", ":blue:"), replace(first_trust, "sts.amazonaws.com", "*"), replace(first_trust, "StringEquals", "StringLike"), replace(first_trust, "__OIDC_ARN__", "*")] {
		d := object.union(first_plan, {"plan": {"planned_values": {"outputs": {"namespace_trust_templates": {"value": {"red": doc}}}}}})
		msgs := aws_eks.deny with input as d
		(count(msgs) == 0) == (doc == first_trust)
	}
}

test_first_plan_refuses_unrelated_unknowns if {
	d := object.union(first_plan, {"plan": {"planned_values": {"outputs": {"namespace_trust_templates": {"value": {"red": first_trust}}}}}})
	[role, provider] := d.plan.resource_changes
	one_failure(object.union(d, {"plan": {"resource_changes": [role]}}), "IRSA trust")
	existing := object.union(role, {"change": {"actions": ["no-op"]}})
	one_failure(object.union(d, {"plan": {"resource_changes": [existing, provider]}}), "IRSA trust")
	one_failure(object.union(d, {"plan": {"configuration": {"root_module": {"resources": []}}}}), "IRSA trust")
}
