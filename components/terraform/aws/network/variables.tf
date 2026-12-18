variable "name" {
  description = "Name of the network, from the stack (D2): the VPC's, and the prefix of its subnets', gateways' and endpoints'."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]{0,99}$", var.name))
    error_message = "name must be 1 to 100 letters, digits and hyphens, starting with a letter or digit."
  }

  validation {
    condition     = !startswith(lower(var.name), "sg-")
    error_message = "name can't start with sg-: it names a security group, and AWS reserves that prefix."
  }
}

variable "tags" {
  description = "Tags for every resource, from the stack (D2)."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = !contains(keys(var.tags), "kubernetes.io/role/elb")
    error_message = "tags can't include kubernetes.io/role/elb: it marks subnets for internet-facing load balancers (D14)."
  }
}

variable "vpc_cidr" {
  description = "The VPC's private IPv4 range, /16 to /19, from the adopter's address plan. It can't change later and must not overlap any other network this one may connect to (D11)."
  type        = string
  nullable    = false

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0)) && try(cidrsubnet(var.vpc_cidr, 0, 0) == var.vpc_cidr, false)
    error_message = "vpc_cidr must be an IPv4 range written from its first address, such as 10.20.0.0/16."
  }

  validation {
    condition     = try(tonumber(split("/", var.vpc_cidr)[1]) >= 16 && tonumber(split("/", var.vpc_cidr)[1]) <= 19, false)
    error_message = "vpc_cidr must be a /16 to a /19: AWS allows no larger VPC, and a smaller one can't hold the NAT subnets (AWS's minimum is a /28)."
  }

  validation {
    condition     = can(regex("^(10\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|192\\.168\\.)", var.vpc_cidr))
    error_message = "vpc_cidr must be a private range (RFC 1918): inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16."
  }
}

variable "egress" {
  description = "Where the private subnets' default route goes. By default, one NAT gateway per zone. `next_hop` sends it to the adopter's firewall or transit network instead, and the component then creates no NAT or internet gateway: either `transit_gateway_id` (the VPC is attached to it), or `vpc_endpoint_ids`, a firewall or Gateway Load Balancer endpoint in this VPC for each zone, by zone name (D11)."
  type = object({
    next_hop = optional(object({
      transit_gateway_id = optional(string)
      vpc_endpoint_ids   = optional(map(string), {})
    }), {})
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.egress.next_hop.transit_gateway_id == null || length(var.egress.next_hop.vpc_endpoint_ids) == 0
    error_message = "egress.next_hop takes transit_gateway_id or vpc_endpoint_ids, not both."
  }

  validation {
    condition     = var.egress.next_hop.transit_gateway_id == null || can(regex("^tgw-[0-9a-f]+$", var.egress.next_hop.transit_gateway_id))
    error_message = "egress.next_hop.transit_gateway_id must be a transit gateway ID, such as tgw-0123456789abcdef0."
  }

  validation {
    condition     = alltrue([for id in values(var.egress.next_hop.vpc_endpoint_ids) : can(regex("^vpce-[0-9a-f]+$", id))])
    error_message = "Each egress.next_hop.vpc_endpoint_ids value must be a VPC endpoint ID, such as vpce-0123456789abcdef0."
  }
}

variable "additional_interface_endpoints" {
  description = "More AWS services to reach privately, by the last part of the endpoint's service name (such as secretsmanager), besides ecr.api, ecr.dkr, kms, logs, sts and S3. Each is billed per zone."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for s in var.additional_interface_endpoints : can(regex("^[a-z0-9][a-z0-9.-]*$", s)) && !startswith(s, "com.amazonaws.")])
    error_message = "Each additional_interface_endpoints entry must be a service's short name, such as secretsmanager, without the com.amazonaws.<region> prefix."
  }

  validation {
    condition     = !contains(var.additional_interface_endpoints, "s3")
    error_message = "additional_interface_endpoints can't include s3: the network already has S3's gateway endpoint, which is free."
  }
}

variable "flow_logs" {
  description = "The flow logs' bucket: its globally unique name, which also names its key's alias, the days to keep logs, and the IAM roles or users (break-glass) that may read them from outside the account's VPC endpoints (D14)."
  type = object({
    bucket_name            = string
    retention_days         = optional(number, 365)
    break_glass_principals = optional(list(string), [])
  })
  nullable = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.flow_logs.bucket_name))
    error_message = "flow_logs.bucket_name must be 3 to 63 lowercase letters, digits and hyphens, starting and ending with a letter or digit. Dots are refused: the key alias can't hold them."
  }

  validation {
    condition     = var.flow_logs.retention_days >= 90 && floor(var.flow_logs.retention_days) == var.flow_logs.retention_days
    error_message = "flow_logs.retention_days must be a whole number of at least 90."
  }

  validation {
    condition     = alltrue([for p in var.flow_logs.break_glass_principals : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:(role|user)/[A-Za-z0-9+=,.@_/-]+$", p))])
    error_message = "Each flow_logs.break_glass_principals entry must be an IAM role or user ARN, such as arn:aws:iam::123456789012:role/break-glass. Wildcards (* and ?) and account roots are refused: ArnNotEquals would read them as patterns."
  }
}

# The shared inputs (D3), declared exactly as in
# components/terraform/test/cluster-interface/variables.shared.tf;
# scripts/check-interface.sh compares them. zone_count's limits are checked in
# main.tf.
variable "zone_count" {
  description = "Availability zones the cluster spans (D12)."
  type        = number
  default     = 3
  nullable    = false
}

variable "kms_rotation_days" {
  description = "Days between automatic rotations of each customer-managed key (D17)."
  type        = number
  default     = 365
  nullable    = false
}
