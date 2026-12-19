# Who may use the cluster (D6, D13). Only two principals get all of it: the
# deploy pipeline, which installs the cluster's own components, and break-glass.
# Each namespace's owner group gets its namespace only.

locals {
  cluster_admins = merge(
    { deploy = var.deploy_principal_arn },
    var.break_glass_group == "" ? {} : { break_glass = var.break_glass_group },
  )
}

resource "aws_eks_access_entry" "admin" {
  for_each = local.cluster_admins

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"

  tags = var.tags

  lifecycle {
    precondition {
      condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", each.value))
      error_message = "break_glass_group must be an IAM role ARN on AWS, such as arn:aws:iam::123456789012:role/break-glass: access entries name roles, whose members the adopter's identity provider decides."
    }
  }
}

resource "aws_eks_access_policy_association" "admin" {
  for_each = local.cluster_admins

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.admin]
}

# The catalog's own NodeClass needs its role admitted; EKS does that by itself
# only for the built-in pools.
resource "aws_eks_access_entry" "node" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_iam_role.node.arn
  type          = "EC2"

  tags = var.tags
}

resource "aws_eks_access_policy_association" "node" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_iam_role.node.arn
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSAutoNodePolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.node]
}
