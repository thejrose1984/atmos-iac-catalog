# Two customer-managed keys, since different services use them (D17): one for
# Kubernetes Secrets, one for node disks and volumes. Each rotates and has the
# longest deletion window AWS allows.

locals {
  account_administers = {
    Sid       = "AccountAdministersThroughIAM"
    Effect    = "Allow"
    Principal = { AWS = "arn:${local.partition}:iam::${local.account_id}:root" }
    Action    = "kms:*"
    Resource  = "*"
  }
}

resource "aws_kms_key" "secrets" {
  count = var.secrets_encryption ? 1 : 0

  description             = "Kubernetes Secrets in EKS cluster ${var.name}"
  enable_key_rotation     = true
  rotation_period_in_days = var.kms_rotation_days
  deletion_window_in_days = 30 # the maximum (D17)

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.account_administers]
  })

  tags = var.tags
}

resource "aws_kms_alias" "secrets" {
  count = var.secrets_encryption ? 1 : 0

  name          = "alias/${var.name}-secrets"
  target_key_id = aws_kms_key.secrets[0].key_id
}

# k8s/eks-auto-mode names this key in its NodeClass and StorageClass.
resource "aws_kms_key" "disks" {
  count = var.disk_encryption_cmk ? 1 : 0

  description             = "Node disks and volumes of EKS cluster ${var.name}"
  enable_key_rotation     = true
  rotation_period_in_days = var.kms_rotation_days
  deletion_window_in_days = 30 # the maximum (D17)

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      local.account_administers,
      # Auto Mode launches nodes and creates volumes as the cluster role. Only
      # through EC2, so the role can't use the key on anything else.
      {
        Sid       = "ClusterEncryptsDisksThroughEC2"
        Effect    = "Allow"
        Principal = { AWS = aws_iam_role.cluster.arn }
        Action    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:CreateGrant", "kms:DescribeKey"]
        Resource  = "*"
        Condition = {
          StringEquals = {
            "kms:CallerAccount" = local.account_id
            "kms:ViaService"    = "ec2.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      },
    ]
  })

  tags = var.tags
}

resource "aws_kms_alias" "disks" {
  count = var.disk_encryption_cmk ? 1 : 0

  name          = "alias/${var.name}-disks"
  target_key_id = aws_kms_key.disks[0].key_id
}
