# Mocked provider: no AWS account, no emulator (ADR 0001, D7). `apply` runs
# against the mock, so the bucket policy's ARNs are known and can be checked.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { id = "acme-ci-tfstate", arn = "arn:aws:s3:::acme-ci-tfstate" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/test" }
  }
  mock_resource "aws_kms_alias" {
    defaults = { arn = "arn:aws:kms:us-east-1:123456789012:alias/acme-ci-tfstate" }
  }
}

variables {
  name                    = "acme-ci-tfstate"
  state_access_principals = ["arn:aws:iam::123456789012:role/deploy"]
}

run "secure_defaults" {
  command = apply

  assert {
    condition     = aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    error_message = "state must be versioned"
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.state.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "state must be encrypted with the customer-managed key"
  }

  assert {
    condition     = aws_kms_key.state.enable_key_rotation && aws_kms_key.state.rotation_period_in_days == 365 && aws_kms_key.state.deletion_window_in_days == 30
    error_message = "the key must rotate yearly and have the 30-day deletion window"
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.state.block_public_acls,
      aws_s3_bucket_public_access_block.state.block_public_policy,
      aws_s3_bucket_public_access_block.state.ignore_public_acls,
      aws_s3_bucket_public_access_block.state.restrict_public_buckets,
    ])
    error_message = "public access must be blocked"
  }

  assert {
    condition     = !aws_s3_bucket.state.force_destroy
    error_message = "Terraform must not delete a bucket that holds state"
  }

  assert {
    condition = toset([for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement : s.Sid]) == toset([
      "DenyInsecureTransport", "DenyTLSBelow12", "DenyOtherPrincipals",
      "DenyNonKMSEncryption", "DenyOtherKeys", "DenyAWSManagedKey",
    ])
    error_message = "the bucket policy must refuse insecure transport, old TLS, other principals and every key but this one"
  }

  assert {
    condition = one([
      for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement : s.Condition.StringNotEqualsIfExists["s3:x-amz-server-side-encryption"]
      if s.Sid == "DenyNonKMSEncryption"
    ]) == ["aws:kms", "aws:kms:dsse"]
    error_message = "a put asking for S3-managed encryption (AES256) must be refused"
  }

  assert {
    condition = one([
      for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement : s.Condition.StringNotEqualsIfExists["s3:x-amz-server-side-encryption-aws-kms-key-id"]
      if s.Sid == "DenyOtherKeys"
    ]) == ["arn:aws:kms:us-east-1:123456789012:key/test", "arn:aws:kms:us-east-1:123456789012:alias/acme-ci-tfstate"]
    error_message = "only this key, by its ARN or its alias ARN, may encrypt state"
  }

  assert {
    condition = one([
      for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement : s.Condition.Null["s3:x-amz-server-side-encryption-aws-kms-key-id"]
      if s.Sid == "DenyAWSManagedKey"
    ]) == "true"
    error_message = "aws:kms with no key named (the AWS-managed aws/s3 key) must be refused"
  }

  assert {
    condition = one([
      for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement : s.Condition.ArnNotEquals["aws:PrincipalArn"]
      if s.Sid == "DenyOtherPrincipals"
    ]) == ["arn:aws:iam::123456789012:role/deploy"]
    error_message = "only the listed principals may use the bucket"
  }

  assert {
    condition     = output.backend.use_lockfile && output.backend.encrypt && output.backend.bucket == "acme-ci-tfstate" && output.backend.kms_key_id == "arn:aws:kms:us-east-1:123456789012:alias/acme-ci-tfstate"
    error_message = "the backend output must turn on native locking and encryption"
  }
}

run "no_principals_refused" {
  command = plan

  variables {
    state_access_principals = []
  }

  expect_failures = [var.state_access_principals]
}

run "account_root_refused" {
  command = plan

  variables {
    state_access_principals = ["arn:aws:iam::123456789012:root"]
  }

  expect_failures = [var.state_access_principals]
}

run "bare_wildcard_refused" {
  command = plan

  variables {
    state_access_principals = ["*"]
  }

  expect_failures = [var.state_access_principals]
}

run "role_wildcard_refused" {
  command = plan

  variables {
    state_access_principals = ["arn:aws:iam::123456789012:role/*"]
  }

  expect_failures = [var.state_access_principals]
}

run "role_single_char_wildcard_refused" {
  command = plan

  variables {
    state_access_principals = ["arn:aws:iam::123456789012:role/deplo?"]
  }

  expect_failures = [var.state_access_principals]
}

run "role_path_accepted" {
  command = plan

  variables {
    state_access_principals = ["arn:aws:iam::123456789012:role/ci/deploy+eu=1,a.b@c_d-e"]
  }
}

run "short_retention_refused" {
  command = plan

  variables {
    noncurrent_version_retention_days = 7
  }

  expect_failures = [var.noncurrent_version_retention_days]
}

run "bad_bucket_name_refused" {
  command = plan

  variables {
    name = "Acme_State"
  }

  expect_failures = [var.name]
}

# A dotted name is a valid bucket name, but not a valid KMS alias.
run "dotted_name_refused" {
  command = plan

  variables {
    name = "acme.ci.tfstate"
  }

  expect_failures = [var.name]
}
