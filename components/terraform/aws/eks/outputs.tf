output "cluster_name" {
  description = "Name of the cluster."
  value       = aws_eks_cluster.this.name
}

output "cluster_arn" {
  description = "ARN of the cluster."
  value       = aws_eks_cluster.this.arn
}

output "cluster_endpoint" {
  description = "URL of the Kubernetes API, reachable only from inside the network."
  value       = aws_eks_cluster.this.endpoint
}

output "cluster_certificate_authority_data" {
  description = "The Kubernetes API's CA certificate, base64-encoded."
  value       = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_security_group_id" {
  description = "Security group EKS creates for the control plane and nodes; the NodeClass selects it."
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "subnet_ids" {
  description = "The cluster's private subnets; the NodeClass selects them."
  value       = var.subnet_ids
}

output "node_role_name" {
  description = "Name of the nodes' IAM role, for the NodeClass."
  value       = aws_iam_role.node.name
}

output "disk_kms_key_arn" {
  description = "Key for node disks and volumes, for the NodeClass and StorageClass. Null when disk_encryption_cmk is false."
  value       = one(aws_kms_key.disks[*].arn)
}

output "oidc_provider_arn" {
  description = "ARN of the cluster's IAM OIDC provider, for roles for service accounts."
  value       = aws_iam_openid_connect_provider.cluster.arn
}

output "audit_log_group_name" {
  description = "CloudWatch log group with the control-plane logs."
  value       = aws_cloudwatch_log_group.cluster.name
}

output "namespace_secrets_role_arns" {
  description = "IRSA role for the external-secrets service account in each workload namespace."
  value       = { for ns, role in aws_iam_role.secrets : ns => role.arn }
}

output "namespace_trust_templates" {
  description = "IRSA trust documents for first-plan validation, before EKS assigns the issuer and IAM assigns the provider ARN."
  value       = local.secrets_trust
}
