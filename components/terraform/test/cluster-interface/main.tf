# The home of the shared cluster inputs (variables.shared.tf; ADR 0001, D3) and
# a fixture that compares their defaults with the stack baseline. It creates
# nothing; cluster_interface.tftest.hcl runs it on both engines.

locals {
  baseline = yamldecode(file("${path.module}/../../../../stacks/catalog/k8s/baseline.yaml")).components.terraform["k8s-cluster/defaults"].vars

  # Every shared input but kubernetes_version, which has no default.
  defaults = {
    secrets_encryption       = var.secrets_encryption
    audit_logs               = var.audit_logs
    local_accounts           = var.local_accounts
    audit_log_retention_days = var.audit_log_retention_days
    kms_rotation_days        = var.kms_rotation_days
    disk_encryption_cmk      = var.disk_encryption_cmk
    deletion_protection      = var.deletion_protection
    alert_destination        = var.alert_destination
    threat_detection         = var.threat_detection
    audit_log_export         = var.audit_log_export
    image_signing            = var.image_signing
    image_scanning           = var.image_scanning
    namespaces               = var.namespaces
    break_glass_group        = var.break_glass_group
    zone_count               = var.zone_count
    backup                   = var.backup
    pull_through_cache       = var.pull_through_cache
  }
}

output "kubernetes_version" {
  description = "The version passed in."
  value       = var.kubernetes_version
}

output "defaults" {
  description = "Each shared input's default."
  value       = local.defaults
}

output "different" {
  description = "Inputs whose default differs from the stack baseline, or that only one of the two has."
  value = sort([
    for name in setunion(keys(local.defaults), setsubtract(keys(local.baseline), ["kubernetes_version"])) : name
    if jsonencode(lookup(local.defaults, name, "missing")) != jsonencode(lookup(local.baseline, name, "missing"))
  ])
}
