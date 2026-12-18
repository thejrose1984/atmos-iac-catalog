output "bucket" {
  description = "Name of the state bucket."
  value       = aws_s3_bucket.state.id
}

output "bucket_arn" {
  description = "ARN of the state bucket."
  value       = aws_s3_bucket.state.arn
}

output "kms_key_arn" {
  description = "ARN of the key that encrypts state."
  value       = aws_kms_key.state.arn
}

output "kms_alias_arn" {
  description = "ARN of the key's alias; the bucket policy accepts it as the backend's kms_key_id."
  value       = aws_kms_alias.state.arn
}

output "backend" {
  description = "Settings for the s3 backend (Atmos backend_type: s3) of every stack that keeps state here. Add `key`; the region is this bucket's."
  value = {
    bucket       = aws_s3_bucket.state.id
    region       = data.aws_region.current.region
    encrypt      = true
    kms_key_id   = aws_kms_alias.state.arn
    use_lockfile = true
  }
}
