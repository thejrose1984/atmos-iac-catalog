# The inputs all three clouds share are in variables.shared.tf (D3).

variable "name" {
  description = "Name of the cluster, from the stack (D2). Its IAM roles, keys and log group are named after it."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]{0,55}$", var.name))
    error_message = "name must be 1 to 56 letters, digits and hyphens, starting with a letter or digit: the role <name>-cluster must fit in IAM's 64 characters."
  }
}

variable "tags" {
  description = "Tags for every resource, from the stack (D2)."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "subnet_ids" {
  description = "Private subnets for the control plane's network interfaces, one per zone: the network component's node_subnet_ids."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(distinct(var.subnet_ids)) >= 2 && length(distinct(var.subnet_ids)) == length(var.subnet_ids)
    error_message = "subnet_ids must list at least two different subnets: EKS needs two zones."
  }

  validation {
    condition     = length(var.subnet_ids) >= var.zone_count
    error_message = "subnet_ids must list a subnet for each of zone_count zones (D12)."
  }
}

variable "deploy_principal_arn" {
  description = "IAM role of the deploy pipeline. It gets cluster-wide access, to install the cluster's own components; besides it only break_glass_group does (D13)."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", var.deploy_principal_arn))
    error_message = "deploy_principal_arn must be an IAM role ARN, such as arn:aws:iam::123456789012:role/deploy."
  }

  validation {
    condition     = var.deploy_principal_arn != var.break_glass_group
    error_message = "deploy_principal_arn and break_glass_group must be different roles: an alert on break-glass use would fire on every deployment."
  }
}

variable "api_client_cidrs" {
  description = "Private IPv4 ranges that may reach the Kubernetes API, besides the cluster itself: where the deploy pipeline, bastion or VPN connects from (D14)."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([
      for c in var.api_client_cidrs :
      can(cidrhost(c, 0)) && can(regex("^(10\\.[0-9.]+/([89]|[12][0-9]|3[0-2])|172\\.(1[6-9]|2[0-9]|3[01])\\.[0-9.]+/(1[2-9]|2[0-9]|3[0-2])|192\\.168\\.[0-9.]+/(1[6-9]|2[0-9]|3[0-2]))$", c))
    ])
    error_message = "Each api_client_cidrs entry must be a range inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16."
  }
}

variable "namespace_secrets_role_names" {
  description = "Account-wide IAM role names supplied by Atmos, keyed by workload namespace."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = keys(var.namespace_secrets_role_names) == keys(var.namespaces)
    error_message = "Supply exactly one secrets role name for each namespace."
  }

  validation {
    condition     = alltrue([for name in var.namespace_secrets_role_names : can(regex("^[A-Za-z0-9+=,.@_-]{1,64}$", name))])
    error_message = "Use valid IAM role names of 1 to 64 characters."
  }

  validation {
    condition     = length(distinct([for name in var.namespace_secrets_role_names : try(lower(name), "")])) == length(var.namespace_secrets_role_names)
    error_message = "IAM role names must be distinct ignoring case."
  }
}
