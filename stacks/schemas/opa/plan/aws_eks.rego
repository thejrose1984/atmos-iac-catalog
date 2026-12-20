# EKS plan rules (ADR 0001, D2, D3, D13, D14, D15, D17). Input: the same as
# plan/aws.rego, which has the helpers. They apply to every aws_eks_cluster,
# whichever component creates it.
package plan.aws_eks

import data.plan.aws.kept
import rego.v1

clusters contains rc if {
	some rc in kept
	rc.type == "aws_eks_cluster"
}

# A block's first element, {} when the block is missing.
block(object_, name) := b if {
	b := object.get(object_, name, [])[0]
} else := {}

# The value of a root variable; null if there is none.
variable(name) := object.get(input.plan, ["variables", name, "value"], null)

# METADATA
# title: The cluster API is private
# custom:
#   controls: [CC6.6, no-public-interfaces]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	vpc := block(c.change.after, "vpc_config")
	not private_only(vpc)
	msg := sprintf("%s: set endpoint_public_access = false and endpoint_private_access = true (D14)", [c.address])
}

private_only(vpc) if {
	vpc.endpoint_public_access == false
	vpc.endpoint_private_access == true
}

# METADATA
# title: Nodes, load balancers and disks are run by Auto Mode, which patches the nodes
# custom:
#   controls: [CC7.1, managed-nodes]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	not auto_mode(c.change.after)
	msg := sprintf("%s: turn on EKS Auto Mode: compute_config, elastic_load_balancing and block_storage all enabled (D2)", [c.address])
}

auto_mode(after) if {
	block(after, "compute_config").enabled == true
	block(block(after, "kubernetes_network_config"), "elastic_load_balancing").enabled == true
	block(block(after, "storage_config"), "block_storage").enabled == true
}

# METADATA
# title: No nodes outside Auto Mode
# custom:
#   controls: [CC7.1, managed-nodes]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type in {"aws_eks_node_group", "aws_eks_fargate_profile"}
	msg := sprintf("%s: nodes come only from EKS Auto Mode (D2)", [rc.address])
}

# The built-in pools use AWS's default NodeClass, whose disks aren't encrypted
# with the catalog's key. k8s/eks-auto-mode creates the pools instead.
#
# METADATA
# title: No built-in node pools, whose disks skip the customer-managed key
# custom:
#   controls: [CC6.1, disk-encryption]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	not no_built_in_pools(c)
	msg := sprintf("%s: compute_config.node_pools must be empty; k8s/eks-auto-mode creates node pools with encrypted disks (D2, D17)", [c.address])
}

no_built_in_pools(c) if {
	object.get(block(c.change.after, "compute_config"), "node_pools", null) in [null, []]
	not object.get(block(object.get(c.change, "after_unknown", {}), "compute_config"), "node_pools", false) == true
}

# METADATA
# title: Kubernetes Secrets are encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, secrets-encryption]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	not secrets_encrypted(c.change)
	msg := sprintf("%s: needs encryption_config for secrets with a customer-managed key_arn (D3, D17)", [c.address])
}

secrets_encrypted(change) if {
	encryption := block(change.after, "encryption_config")
	"secrets" in encryption.resources
	key_named(block(encryption, "provider"))
}

# A key the same plan creates has no ARN yet.
secrets_encrypted(change) if {
	"secrets" in block(change.after, "encryption_config").resources
	block(block(change.after_unknown, "encryption_config"), "provider").key_arn == true
}

key_named(provider) if {
	is_string(provider.key_arn)
	trim_space(provider.key_arn) != ""
}

# METADATA
# title: Cluster access only through IAM access entries
# custom:
#   controls: [CC6.1, cluster-identity]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	not access_entries_only(block(c.change.after, "access_config"))
	msg := sprintf("%s: access_config needs authentication_mode = \"API\" and bootstrap_cluster_creator_admin_permissions = false (D13)", [c.address])
}

access_entries_only(access) if {
	access.authentication_mode == "API"
	access.bootstrap_cluster_creator_admin_permissions == false
}

# Auto Mode's nodes join through this policy; it gives people nothing.
node_policy := "AmazonEKSAutoNodePolicy"

# METADATA
# title: Cluster-wide access only for break-glass and the deploy pipeline
# custom:
#   controls: [CC6.3, CC6.2, namespace-access, break-glass]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type == "aws_eks_access_policy_association"
	not block(rc.change.after, "access_scope").type == "namespace"
	not endswith(object.get(rc.change.after, "policy_arn", ""), sprintf("/%s", [node_policy]))
	not cluster_wide_allowed(rc.change.after)
	msg := sprintf("%s: only break_glass_group and deploy_principal_arn may have cluster-wide access; scope the others to their namespace (D6, D13)", [rc.address])
}

cluster_wide_allowed(after) if {
	is_string(after.principal_arn)
	after.principal_arn != ""
	after.principal_arn in {variable("break_glass_group"), variable("deploy_principal_arn")}
}

# Groups get their rights from RBAC objects the plan can't see.
#
# METADATA
# title: Access entries name no Kubernetes groups
# custom:
#   controls: [CC6.3, namespace-access]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type == "aws_eks_access_entry"
	groups := object.get(rc.change.after, "kubernetes_groups", null)
	not groups in [null, []]
	msg := sprintf("%s: use an access policy association, not kubernetes_groups, whose rights the plan can't show (D13)", [rc.address])
}

# METADATA
# title: Clusters can't be deleted by accident
# custom:
#   controls: [A1.2, deletion-protection]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	not object.get(c.change.after, "deletion_protection", null) == true
	not variable("deletion_protection") == false
	msg := sprintf("%s: deletion_protection must be true, unless the stack turns the shared input off (D17)", [c.address])
}

audit_types := {"api", "audit", "authenticator"}

# METADATA
# title: Control-plane audit logs are on
# custom:
#   controls: [CC7.2, audit-logging]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	enabled := {t | some t in object.get(c.change.after, "enabled_cluster_log_types", [])}
	missing := audit_types - enabled
	count(missing) > 0
	msg := sprintf("%s: enabled_cluster_log_types needs %s (D3, D13)", [c.address, concat(", ", sort(missing))])
}

log_group_name(c) := sprintf("/aws/eks/%s/cluster", [c.change.after.name])

# METADATA
# title: Audit logs are kept as long as the stack asks
# description: >-
#   EKS creates a log group that never expires if there is none, so the
#   component must create it. The soc2 stack rule sets the 365-day floor.
# custom:
#   controls: [CC7.2, audit-log-retention]
#   clouds: [aws]
deny contains msg if {
	some c in clusters
	not retained(c)
	msg := sprintf("%s: needs an aws_cloudwatch_log_group named %s that keeps logs for at least audit_log_retention_days (D17)", [c.address, log_group_name(c)])
}

retained(c) if {
	some rc in kept
	rc.type == "aws_cloudwatch_log_group"
	rc.change.after.name == log_group_name(c)
	keeps(rc.change.after.retention_in_days, variable("audit_log_retention_days"))
}

# 0 means the logs never expire.
keeps(days, _) if days == 0

keeps(days, wanted) if {
	is_number(days)
	to_number(wanted) <= days
}

# METADATA
# title: Audit logs are exported to the destination the stack names
# custom:
#   controls: [CC7.2, audit-log-export]
#   clouds: [aws]
deny contains msg if {
	destination := variable("audit_log_export")
	not destination in [null, ""]
	some c in clusters
	not exported(c, destination)
	msg := sprintf("%s: needs an aws_cloudwatch_log_subscription_filter from %s to audit_log_export, with an empty filter_pattern (D15)", [c.address, log_group_name(c)])
}

# An empty pattern sends everything.
exported(c, destination) if {
	some rc in kept
	rc.type == "aws_cloudwatch_log_subscription_filter"
	rc.change.after.log_group_name == log_group_name(c)
	rc.change.after.destination_arn == destination
	rc.change.after.filter_pattern == ""
}

# METADATA
# title: Each EKS namespace grants edit only to its declared owner
# custom:
#   controls: [CC6.3, namespace-access]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type == "aws_eks_access_policy_association"
	scope := block(rc.change.after, "access_scope")
	scope.type == "namespace"
	not owned_scope(rc.change.after, scope)
	msg := sprintf("%s: grant edit to the owner of exactly one declared namespace (D6)", [rc.address])
}

owned_scope(after, scope) if {
	[ns] := scope.namespaces
	regex.match("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", ns)
	variable("namespaces")[ns].owner_group == after.principal_arn
	not cluster_wide_allowed(after)
	endswith(after.policy_arn, "/AmazonEKSEditPolicy")
}

# METADATA
# title: EKS secrets roles read only their own namespace prefix
# custom:
#   controls: [CC6.3, namespace-access]
#   clouds: [aws]
deny contains msg if {
	some rc in kept
	rc.type == "aws_iam_role_policy"
	rc.name == "secrets"
	input.component == "aws/eks"
	not isolated_secrets(rc)
	msg := sprintf("%s: limit Secrets Manager reads to the cluster and namespace prefix (D6)", [rc.address])
}

isolated_secrets(rc) if {
	ns := rc.index
	ns in object.keys(variable("namespaces"))
	policy := json.unmarshal(rc.change.after.policy)
	[stmt] := policy.Statement
	stmt.Effect == "Allow"
	{a | some a in stmt.Action} == {"secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"}
	is_array(stmt.Action)
	rc.change.after.role == variable("namespace_secrets_role_names")[ns]
	stmt.Resource == sprintf("arn:%s:secretsmanager:%s:%s:secret:%s/%s/*", [
		current("aws_partition").partition,
		current("aws_region").region,
		current("aws_caller_identity").account_id,
		variable("name"), ns,
	])
}

# Compare with the provider's data sources, independently of the policy ARN.
current(kind) := values if {
	# Terraform records refreshed data sources in prior_state.
	[values] := [r.values |
		some r in input.plan.prior_state.values.root_module.resources
		r.address == sprintf("data.%s.current", [kind])
	]
}

# METADATA
# title: Only the namespace SecretStore service account may assume its EKS role
# custom:
#   controls: [CC6.3, namespace-access]
#   clouds: [aws]
deny contains msg if some msg in trust_violations

trust_violations contains msg if {
	input.component == "aws/eks"
	some rc in kept
	rc.type == "aws_iam_role"
	rc.name == "secrets"
	not valid_trust(rc)
	msg := sprintf("%s: restrict IRSA trust to this cluster and namespace's external-secrets service account (D6)", [rc.address])
}

valid_trust(rc) if {
	ns := rc.index
	ns in object.keys(variable("namespaces"))
	rc.change.after.name == variable("namespace_secrets_role_names")[ns]
	some provider in kept
	provider.address == "aws_iam_openid_connect_provider.cluster"
	valid_document(rc, provider)
}

# On creation, check the template used by this role. An unknown policy
# by itself never establishes a safe subject or audience.
valid_document(rc, provider) if {
	"create" in rc.change.actions
	rc.change.after_unknown.assume_role_policy == true
	not rc.change.after.assume_role_policy
	"create" in provider.change.actions
	provider.change.after_unknown.arn == true
	some role in input.plan.configuration.root_module.resources
	role.address == "aws_iam_role.secrets"
	refs := role.expressions.assume_role_policy.references
	"local.secrets_trust" in refs
	"each.key" in refs
	"aws_iam_openid_connect_provider.cluster.arn" in refs
	"local.issuer" in refs
	template := input.plan.planned_values.outputs.namespace_trust_templates.value[rc.index]
	exact_trust(template, rc.index, "__ISSUER__", "__OIDC_ARN__")
}

valid_document(rc, provider) if {
	some c in clusters
	c.address == "aws_eks_cluster.this"
	issuer := trim_prefix(c.change.after.identity[0].oidc[0].issuer, "https://")
	arn := sprintf("arn:%s:iam::%s:oidc-provider/%s", [current("aws_partition").partition, current("aws_caller_identity").account_id, issuer])
	provider.change.after.arn == arn
	exact_trust(rc.change.after.assume_role_policy, rc.index, issuer, arn)
}

exact_trust(document, ns, issuer, arn) if {
	[stmt] := json.unmarshal(document).Statement
	stmt.Effect == "Allow"
	stmt.Action == "sts:AssumeRoleWithWebIdentity"
	stmt.Principal == {"Federated": arn}
	stmt.Condition == {"StringEquals": {
		sprintf("%s:aud", [issuer]): "sts.amazonaws.com",
		sprintf("%s:sub", [issuer]): sprintf("system:serviceaccount:%s:external-secrets", [ns]),
	}}
}
