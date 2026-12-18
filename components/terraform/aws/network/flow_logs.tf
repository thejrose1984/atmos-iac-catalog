# Flow logs for the whole VPC, so for every zone's subnets (D11), in a bucket of
# their own, encrypted with a customer-managed key (D2, D17).

locals {
  account_id  = data.aws_caller_identity.current.account_id
  partition   = data.aws_partition.current.partition
  bucket_name = var.flow_logs.bucket_name

  # Built from the name, not read from the bucket, so the policy below is known
  # at plan time and the plan rules can read it.
  bucket_arn = "arn:${local.partition}:s3:::${local.bucket_name}"

  # Only log deliveries from this account and region.
  log_delivery_source = {
    StringEquals = { "aws:SourceAccount" = local.account_id }
    ArnLike      = { "aws:SourceArn" = "arn:${local.partition}:logs:${data.aws_region.current.region}:${local.account_id}:*" }
  }
}

resource "aws_kms_key" "flow_logs" {
  description             = "VPC flow logs in s3://${local.bucket_name}"
  enable_key_rotation     = true
  rotation_period_in_days = var.kms_rotation_days
  deletion_window_in_days = 30 # the maximum (D17)

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdministersThroughIAM"
        Effect    = "Allow"
        Principal = { AWS = "arn:${local.partition}:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "LogDeliveryEncrypts"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource  = "*"
        Condition = local.log_delivery_source
      },
    ]
  })

  tags = var.tags
}

resource "aws_kms_alias" "flow_logs" {
  name          = "alias/${local.bucket_name}"
  target_key_id = aws_kms_key.flow_logs.key_id
}

resource "aws_s3_bucket" "flow_logs" {
  bucket        = local.bucket_name
  force_destroy = false
  tags          = var.tags
}

resource "aws_s3_bucket_ownership_controls" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "flow_logs" {
  bucket                  = aws_s3_bucket.flow_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.flow_logs.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  # Versioning has to be on before earlier versions can expire.
  depends_on = [aws_s3_bucket_versioning.flow_logs]

  rule {
    id     = "expire-flow-logs"
    status = "Enabled"

    filter {}

    expiration {
      days = var.flow_logs.retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_policy" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  # The public access block must exist first, or S3 may refuse the policy.
  depends_on = [aws_s3_bucket_public_access_block.flow_logs]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "DenyTLSBelow12"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]
        Condition = { NumericLessThan = { "s3:TlsVersion" = "1.2" } }
      },
      # D14: the logs can be read or changed only through a VPC endpoint of this
      # account. A request from outside any endpoint has no aws:VpceAccount, and
      # StringNotEquals matches a missing key. It covers objects, not the
      # bucket's settings: this component creates the network, so whoever
      # applies it may have no endpoint to come through yet, and would lock
      # themselves out of the bucket.
      {
        Sid       = "DenyOutsideOurVpcEndpoints"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:GetObject*", "s3:PutObject*", "s3:DeleteObject*", "s3:RestoreObject", "s3:AbortMultipartUpload"]
        Resource  = "${local.bucket_arn}/*"
        Condition = merge(
          {
            StringNotEquals = { "aws:VpceAccount" = local.account_id }
            Bool            = { "aws:PrincipalIsAWSService" = "false" }
          },
          length(var.flow_logs.break_glass_principals) == 0 ? {} : {
            ArnNotEquals = { "aws:PrincipalArn" = var.flow_logs.break_glass_principals }
          },
        )
      },
      # The two statements AWS asks for. Without them it adds its own to the
      # policy, which every later plan would then remove.
      {
        Sid       = "AWSLogDeliveryWrite"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${local.bucket_arn}/AWSLogs/${local.account_id}/*"
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = local.account_id
            "s3:x-amz-acl"      = "bucket-owner-full-control"
          }
          ArnLike = local.log_delivery_source.ArnLike
        }
      },
      {
        Sid       = "AWSLogDeliveryAclCheck"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = local.bucket_arn
        Condition = local.log_delivery_source
      },
    ]
  })
}

resource "aws_flow_log" "this" {
  vpc_id                   = aws_vpc.this.id
  traffic_type             = "ALL"
  log_destination_type     = "s3"
  log_destination          = aws_s3_bucket.flow_logs.arn
  max_aggregation_interval = 60

  tags = merge(var.tags, { Name = var.name })

  # Delivery fails until the bucket accepts and encrypts it.
  depends_on = [
    aws_s3_bucket_policy.flow_logs,
    aws_s3_bucket_server_side_encryption_configuration.flow_logs,
  ]
}
