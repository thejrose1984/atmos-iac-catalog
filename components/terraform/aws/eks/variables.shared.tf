# tflint-ignore-file: terraform_unused_declarations
#
# The inputs every cluster component shares (ADR 0001, D3). This is the source:
# aws/eks, azure/aks and gcp/gke each carry an exact copy, so the names, types
# and defaults can't drift apart. Change it here, then run
# `./scripts/check-interface.sh --write`; `atmos catalog lint` compares them.
#
# stacks/catalog/k8s/baseline.yaml sets the same defaults in stack
# configuration, where the policy reads them; `atmos catalog test` checks that
# the two agree.
#
# The tflint line above, which must come first: a component may not use every
# shared input itself. Others are for the policy, or for the components that
# run in the cluster.

variable "kubernetes_version" {
  description = "Kubernetes minor version, such as \"1.x\". Pinned on EKS; the starting version on AKS and GKE, which upgrade themselves (D5)."
  type        = string
  nullable    = false
}

variable "secrets_encryption" {
  description = "Encrypt Kubernetes Secrets with a customer-managed key."
  type        = bool
  default     = true
  nullable    = false
}

variable "audit_logs" {
  description = "Send control-plane audit logs to the cloud's log service."
  type        = bool
  default     = true
  nullable    = false
}

variable "local_accounts" {
  description = "Allow cluster credentials that aren't cloud identities."
  type        = bool
  default     = false
  nullable    = false
}

variable "audit_log_retention_days" {
  description = "Days to keep audit logs (D17)."
  type        = number
  default     = 365
  nullable    = false
}

variable "kms_rotation_days" {
  description = "Days between automatic rotations of each customer-managed key (D17)."
  type        = number
  default     = 365
  nullable    = false
}

variable "disk_encryption_cmk" {
  description = "Encrypt node disks and volumes with a customer-managed key. On AKS and GKE it can be set only when the cluster is created (D17)."
  type        = bool
  default     = true
  nullable    = false
}

variable "deletion_protection" {
  description = "Protect the cluster and its keys from deletion (D17)."
  type        = bool
  default     = true
  nullable    = false
}

variable "alert_destination" {
  description = "Where alerts go: an SNS topic, action group or notification channel (D15)."
  type        = string
  default     = ""
  nullable    = false
}

variable "threat_detection" {
  description = "Name of the threat detection service the adopter runs, such as guardduty, defender or scc (D15)."
  type        = string
  default     = ""
  nullable    = false
}

variable "audit_log_export" {
  description = "Audit log destination outside the cluster's account, subscription or project (D15)."
  type        = string
  default     = ""
  nullable    = false
}

variable "image_signing" {
  description = "Image signature verifiers by name (cosign, notation), each with its public keys or certificates. Never a private key (D16)."
  type = map(object({
    keys         = optional(list(string), [])
    certificates = optional(list(string), [])
  }))
  default  = {}
  nullable = false
}

variable "image_scanning" {
  description = "Name of the image scanner the adopter runs, such as inspector, defender or artifact-analysis (D15)."
  type        = string
  default     = ""
  nullable    = false
}

variable "namespaces" {
  description = "Workload namespaces by name: the group that owns each, its resource quota and its default container limits (D6, D13)."
  type = map(object({
    owner_group = string
    quota       = optional(map(string), {})
    limits      = optional(map(string), {})
  }))
  default  = {}
  nullable = false
}

variable "break_glass_group" {
  description = "Group with cluster-admin for emergencies; using it raises an alert (D13)."
  type        = string
  default     = ""
  nullable    = false
}

variable "zone_count" {
  description = "Availability zones the cluster spans (D12)."
  type        = number
  default     = 3
  nullable    = false
}

variable "backup" {
  description = "Velero backups: whether they run, the cron schedule, and how long each is kept, which is also the bucket's lock period (D12)."
  type = object({
    enabled  = optional(bool, true)
    schedule = optional(string, "0 3 * * *")
    ttl      = optional(string, "720h")
  })
  default  = {}
  nullable = false
}

variable "pull_through_cache" {
  description = "Pull images through a registry cache in the cloud account (D9)."
  type = object({
    enabled = optional(bool, false)
  })
  default  = {}
  nullable = false
}
