# D6. An EKS access entry is unique per principal within a cluster.
locals {
  issuer = trimprefix(aws_eks_cluster.this.identity[0].oidc[0].issuer, "https://")
  owners = [for ns in var.namespaces : lower(ns.owner_group)]
}

resource "aws_eks_access_entry" "owner" {
  for_each = var.namespaces

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value.owner_group
  type          = "STANDARD"
  tags          = var.tags

  lifecycle {
    precondition {
      condition     = length(each.key) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", each.key)) && !startswith(each.key, "kube-") && !contains(["default", "velero", "external-secrets", "gatekeeper-system", "compliance-evidence"], each.key)
      error_message = "Use a Kubernetes workload namespace name outside the system namespaces."
    }
    precondition {
      condition     = can(regex("^arn:${local.partition}:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", each.value.owner_group)) && !contains([for arn in values(local.cluster_admins) : lower(arn)], lower(each.value.owner_group)) && length(distinct(local.owners)) == length(local.owners)
      error_message = "Each owner_group must be a distinct IAM role ARN separate from deploy and break-glass."
    }
  }
}

resource "aws_eks_access_policy_association" "owner" {
  for_each = var.namespaces

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value.owner_group
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"

  access_scope {
    type       = "namespace"
    namespaces = [each.key]
  }

  depends_on = [aws_eks_access_entry.owner]
}

# EKS assigns the issuer at creation. Expose the exact templates to OPA
# before either provider identifier is known (D6).
locals {
  secrets_trust = {
    for ns in keys(var.namespaces) : ns => jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Principal = { Federated = "__OIDC_ARN__" }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "__ISSUER__:aud" = "sts.amazonaws.com"
            "__ISSUER__:sub" = "system:serviceaccount:${ns}:external-secrets"
          }
        }
      }]
    })
  }
}

resource "aws_iam_role" "secrets" {
  for_each = var.namespaces

  name = lookup(var.namespace_secrets_role_names, each.key, null)
  tags = var.tags
  assume_role_policy = replace(
    replace(local.secrets_trust[each.key], "__OIDC_ARN__", aws_iam_openid_connect_provider.cluster.arn),
    "__ISSUER__", local.issuer
  )
}

resource "aws_iam_role_policy" "secrets" {
  for_each = var.namespaces

  name = "read-namespace-secrets"
  role = aws_iam_role.secrets[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      Resource = "arn:${local.partition}:secretsmanager:${data.aws_region.current.region}:${local.account_id}:secret:${var.name}/${each.key}/*"
    }]
  })
}
