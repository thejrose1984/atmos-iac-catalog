# An EKS Auto Mode cluster (ADR 0001, D2, D3, D13, D14, D17): AWS runs the
# control plane, nodes, disks and load balancers.
#
# What can't be weakened from a stack is fixed here: the API has no public
# endpoint, access is only through IAM access entries, and Auto Mode's built-in
# node pools are off, since their disks wouldn't use the catalog's key. The
# cluster therefore has no nodes until k8s/eks-auto-mode creates its NodeClass
# and NodePools. IAM roles: iam.tf. Keys: kms.tf. Who gets in: access.tf.
# Audit logs: logs.tf.

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
}

resource "aws_eks_cluster" "this" {
  name     = var.name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  deletion_protection           = var.deletion_protection
  bootstrap_self_managed_addons = false # Auto Mode has its own
  enabled_cluster_log_types     = var.audit_logs ? ["api", "audit", "authenticator", "controllerManager", "scheduler"] : []

  vpc_config {
    subnet_ids              = var.subnet_ids
    endpoint_public_access  = false
    endpoint_private_access = true
  }

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = false
  }

  # Auto Mode: all three are on together, or AWS refuses them.
  compute_config {
    enabled = true
  }

  kubernetes_network_config {
    elastic_load_balancing {
      enabled = true
    }
  }

  storage_config {
    block_storage {
      enabled = true
    }
  }

  dynamic "encryption_config" {
    for_each = var.secrets_encryption ? [1] : []

    content {
      resources = ["secrets"]

      provider {
        key_arn = aws_kms_key.secrets[0].arn
      }
    }
  }

  tags = var.tags

  lifecycle {
    precondition {
      condition     = !var.local_accounts
      error_message = "local_accounts must be false: EKS has only IAM identities, through access entries (D13)."
    }
  }

  # The log group must exist first, or EKS creates one that never expires. The
  # role must keep its permissions until the cluster is gone.
  depends_on = [
    aws_cloudwatch_log_group.cluster,
    aws_iam_role_policy_attachment.cluster,
    aws_iam_role_policy.cluster_secrets_key,
  ]
}

# The API is private, and the cluster's security group admits only the cluster
# itself. The adopter's pipeline, bastion or VPN comes from these ranges (D14).
resource "aws_vpc_security_group_ingress_rule" "api_clients" {
  for_each = var.api_client_cidrs

  security_group_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  description       = "Kubernetes API from ${each.key}"
  cidr_ipv4         = each.key
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443

  tags = var.tags
}

# IAM roles for service accounts: External Secrets Operator needs one per
# namespace, which Pod Identity can't give it (docs/policy-and-tenancy.md).
resource "aws_iam_openid_connect_provider" "cluster" {
  url            = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]

  tags = var.tags
}
