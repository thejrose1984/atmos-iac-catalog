# Mocked provider: no AWS account, no emulator (ADR 0001, D7). `apply` runs
# against the mock, so IDs and policies are known and can be checked.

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
  # Out of order, as the API may return them.
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1c", "us-east-1a", "us-east-1d", "us-east-1b"] }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/test" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::acme-ci-flow-logs" }
  }
}

variables {
  name      = "acme-ci"
  vpc_cidr  = "10.20.0.0/16"
  flow_logs = { bucket_name = "acme-ci-flow-logs" }
}

run "zones_and_addresses" {
  command = apply

  assert {
    condition     = tolist(output.zones) == tolist(["us-east-1a", "us-east-1b", "us-east-1c"])
    error_message = "the first three zones by name must be used, whatever order the API returns them in"
  }

  assert {
    condition     = { for z, s in aws_subnet.node : z => s.cidr_block } == { us-east-1a = "10.20.0.0/19", us-east-1b = "10.20.32.0/19", us-east-1c = "10.20.64.0/19" }
    error_message = "node subnets must follow the address plan in docs/networking.md"
  }

  assert {
    condition     = { for z, s in aws_subnet.endpoint : z => s.cidr_block } == { us-east-1a = "10.20.224.0/22", us-east-1b = "10.20.228.0/22", us-east-1c = "10.20.232.0/22" }
    error_message = "endpoint subnets must follow the address plan in docs/networking.md"
  }

  assert {
    condition     = { for z, s in aws_subnet.nat : z => s.cidr_block } == { us-east-1a = "10.20.252.0/25", us-east-1b = "10.20.252.128/25", us-east-1c = "10.20.253.0/25" }
    error_message = "NAT subnets must follow the address plan in docs/networking.md"
  }

  assert {
    condition = alltrue([
      for s in concat(values(aws_subnet.node), values(aws_subnet.endpoint), values(aws_subnet.nat)) :
      !s.map_public_ip_on_launch && !contains(keys(s.tags), "kubernetes.io/role/elb")
    ])
    error_message = "no subnet may hand out public IPs or be tagged for internet-facing load balancers"
  }

  assert {
    condition     = alltrue([for s in values(aws_subnet.node) : s.tags["kubernetes.io/role/internal-elb"] == "1"])
    error_message = "node subnets must be tagged for internal load balancers"
  }

  assert {
    condition     = length(aws_default_security_group.this.ingress) == 0 && length(aws_default_security_group.this.egress) == 0
    error_message = "the default security group must allow nothing"
  }
}

run "one_nat_gateway_per_zone" {
  command = apply

  assert {
    condition = alltrue([
      for z in output.zones :
      aws_route.egress[z].nat_gateway_id == aws_nat_gateway.this[z].id
      && aws_route.egress[z].route_table_id == aws_route_table.node[z].id
      && aws_route_table_association.node[z].route_table_id == aws_route_table.node[z].id
      && aws_route_table_association.node[z].subnet_id == aws_subnet.node[z].id
      && aws_nat_gateway.this[z].subnet_id == aws_subnet.nat[z].id
    ])
    error_message = "each zone's nodes must leave through the NAT gateway in that zone"
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 3 && length(output.nat_public_ips) == 3
    error_message = "three zones need three NAT gateways"
  }
}

run "private_access_to_aws" {
  command = apply

  assert {
    condition     = tolist(keys(aws_vpc_endpoint.interface)) == tolist(["ecr.api", "ecr.dkr", "kms", "logs", "sts"])
    error_message = "ECR, KMS, CloudWatch Logs and STS must have endpoints"
  }

  assert {
    condition = alltrue([
      for e in values(aws_vpc_endpoint.interface) :
      e.private_dns_enabled && toset(e.subnet_ids) == toset(output.endpoint_subnet_ids) && toset(e.security_group_ids) == toset([aws_security_group.endpoints.id])
    ])
    error_message = "interface endpoints must be in every zone's endpoint subnet, with private DNS and their own security group"
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway" && toset(aws_vpc_endpoint.s3.route_table_ids) == toset(concat(output.node_route_table_ids, [aws_route_table.endpoint.id]))
    error_message = "every private route table must reach S3 through the gateway endpoint"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.endpoints_https.cidr_ipv4 == "10.20.0.0/16" && aws_vpc_security_group_ingress_rule.endpoints_https.from_port == 443 && aws_vpc_security_group_ingress_rule.endpoints_https.to_port == 443
    error_message = "endpoints must accept HTTPS from this VPC only"
  }
}

run "flow_logs" {
  command = apply

  assert {
    condition     = aws_flow_log.this.traffic_type == "ALL" && aws_flow_log.this.vpc_id == aws_vpc.this.id && aws_flow_log.this.log_destination == aws_s3_bucket.flow_logs.arn
    error_message = "all of the VPC's traffic must be logged to the bucket"
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.flow_logs.rule).apply_server_side_encryption_by_default).kms_master_key_id == aws_kms_key.flow_logs.arn
    error_message = "flow logs must be encrypted with their customer-managed key"
  }

  assert {
    condition     = aws_kms_key.flow_logs.enable_key_rotation && aws_kms_key.flow_logs.rotation_period_in_days == 365 && aws_kms_key.flow_logs.deletion_window_in_days == 30
    error_message = "the key must rotate yearly and have the 30-day deletion window"
  }

  assert {
    condition = one([for s in jsondecode(aws_kms_key.flow_logs.policy).Statement : s.Condition if s.Sid == "LogDeliveryEncrypts"]) == {
      StringEquals = { "aws:SourceAccount" = "123456789012" }
      ArnLike      = { "aws:SourceArn" = "arn:aws:logs:us-east-1:123456789012:*" }
    }
    error_message = "log delivery may use the key only for this account and region"
  }

  assert {
    condition     = one(aws_s3_bucket_lifecycle_configuration.flow_logs.rule).expiration[0].days == 365
    error_message = "flow logs must be kept for a year by default"
  }

  assert {
    condition = toset([for s in jsondecode(aws_s3_bucket_policy.flow_logs.policy).Statement : s.Sid]) == toset([
      "DenyInsecureTransport", "DenyTLSBelow12", "DenyOutsideOurVpcEndpoints", "AWSLogDeliveryWrite", "AWSLogDeliveryAclCheck",
    ])
    error_message = "the bucket policy must refuse insecure transport, old TLS and requests from outside, and allow only log delivery"
  }

  assert {
    condition = one([for s in jsondecode(aws_s3_bucket_policy.flow_logs.policy).Statement : s.Condition if s.Sid == "DenyOutsideOurVpcEndpoints"]) == {
      StringNotEquals = { "aws:VpceAccount" = "123456789012" }
      Bool            = { "aws:PrincipalIsAWSService" = "false" }
    }
    error_message = "only this account's VPC endpoints and AWS services may reach the logs"
  }

  # An s3:* here would lock out whoever applies this before the network exists.
  assert {
    condition     = alltrue([for a in one([for s in jsondecode(aws_s3_bucket_policy.flow_logs.policy).Statement : s.Action if s.Sid == "DenyOutsideOurVpcEndpoints"]) : !can(regex("^s3:(\\*|.*Bucket)", a))])
    error_message = "the endpoint rule must cover objects, not the bucket's settings"
  }
}

run "break_glass_reads_from_outside" {
  command = apply

  variables {
    flow_logs = {
      bucket_name            = "acme-ci-flow-logs"
      break_glass_principals = ["arn:aws:iam::123456789012:role/break-glass"]
    }
  }

  assert {
    condition     = one([for s in jsondecode(aws_s3_bucket_policy.flow_logs.policy).Statement : s.Condition.ArnNotEquals["aws:PrincipalArn"] if s.Sid == "DenyOutsideOurVpcEndpoints"]) == ["arn:aws:iam::123456789012:role/break-glass"]
    error_message = "break-glass must be exempt from the endpoint rule"
  }
}

run "transit_gateway_replaces_nat" {
  command = apply

  variables {
    egress = { next_hop = { transit_gateway_id = "tgw-0123456789abcdef0" } }
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 0 && length(aws_internet_gateway.this) == 0 && length(aws_eip.nat) == 0 && length(aws_subnet.nat) == 0
    error_message = "a next hop replaces the NAT and internet gateways"
  }

  assert {
    condition     = alltrue([for r in values(aws_route.egress) : r.transit_gateway_id == "tgw-0123456789abcdef0" && r.nat_gateway_id == null])
    error_message = "every zone's default route must go to the transit gateway"
  }

  assert {
    condition     = toset(aws_ec2_transit_gateway_vpc_attachment.egress[0].subnet_ids) == toset(output.endpoint_subnet_ids)
    error_message = "the attachment must span every zone"
  }
}

run "firewall_endpoints_replace_nat" {
  command = apply

  variables {
    egress = { next_hop = { vpc_endpoint_ids = {
      us-east-1a = "vpce-0a", us-east-1b = "vpce-0b", us-east-1c = "vpce-0c"
    } } }
  }

  assert {
    condition     = { for z, r in aws_route.egress : z => r.vpc_endpoint_id } == { us-east-1a = "vpce-0a", us-east-1b = "vpce-0b", us-east-1c = "vpce-0c" }
    error_message = "each zone's default route must go to that zone's firewall endpoint"
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 0 && length(aws_ec2_transit_gateway_vpc_attachment.egress) == 0
    error_message = "firewall endpoints replace NAT and need no transit gateway"
  }
}

run "adding_a_zone_moves_nothing" {
  command = apply

  variables {
    zone_count = 4
  }

  assert {
    condition     = aws_subnet.node["us-east-1a"].cidr_block == "10.20.0.0/19" && aws_subnet.endpoint["us-east-1c"].cidr_block == "10.20.232.0/22" && aws_subnet.node["us-east-1d"].cidr_block == "10.20.96.0/19"
    error_message = "a fourth zone must leave the first three zones' ranges alone"
  }
}

run "smallest_range_accepted" {
  command = apply

  variables {
    vpc_cidr = "10.20.32.0/19"
  }

  assert {
    condition     = aws_subnet.nat["us-east-1a"].cidr_block == "10.20.63.128/28"
    error_message = "a /19 must leave /28 NAT subnets, the smallest AWS allows"
  }
}

run "extra_endpoint_added" {
  command = plan

  variables {
    additional_interface_endpoints = ["secretsmanager"]
  }

  assert {
    condition     = aws_vpc_endpoint.interface["secretsmanager"].service_name == "com.amazonaws.us-east-1.secretsmanager" && length(aws_vpc_endpoint.interface) == 6
    error_message = "an extra endpoint must be added to the default five"
  }
}

# --- Refused inputs ----------------------------------------------------------

run "firewall_endpoint_missing_for_a_zone_refused" {
  command = plan

  variables {
    egress = { next_hop = { vpc_endpoint_ids = { us-east-1a = "vpce-0a" } } }
  }

  expect_failures = [aws_route_table.node]
}

run "two_next_hops_refused" {
  command = plan

  variables {
    egress = { next_hop = {
      transit_gateway_id = "tgw-0123456789abcdef0"
      vpc_endpoint_ids   = { us-east-1a = "vpce-0a", us-east-1b = "vpce-0b", us-east-1c = "vpce-0c" }
    } }
  }

  expect_failures = [var.egress]
}

run "bad_transit_gateway_refused" {
  command = plan

  variables {
    egress = { next_hop = { transit_gateway_id = "igw-0123456789abcdef0" } }
  }

  expect_failures = [var.egress]
}

run "bad_firewall_endpoint_refused" {
  command = plan

  variables {
    egress = { next_hop = { vpc_endpoint_ids = { us-east-1a = "eni-0a", us-east-1b = "vpce-0b", us-east-1c = "vpce-0c" } } }
  }

  expect_failures = [var.egress]
}

run "too_many_zones_for_the_region_refused" {
  command = plan

  variables {
    zone_count = 5
  }

  expect_failures = [data.aws_availability_zones.this]
}

run "zero_zones_refused" {
  command = plan

  variables {
    zone_count = 0
  }

  expect_failures = [data.aws_availability_zones.this]
}

run "public_range_refused" {
  command = plan

  variables {
    vpc_cidr = "52.20.0.0/16"
  }

  expect_failures = [var.vpc_cidr]
}

run "host_bits_refused" {
  command = plan

  variables {
    vpc_cidr = "10.20.5.0/16"
  }

  expect_failures = [var.vpc_cidr]
}

run "small_range_refused" {
  command = plan

  variables {
    vpc_cidr = "10.20.0.0/20"
  }

  expect_failures = [var.vpc_cidr]
}

run "public_load_balancer_tag_refused" {
  command = plan

  variables {
    tags = { "kubernetes.io/role/elb" = "1" }
  }

  expect_failures = [var.tags]
}

run "reserved_name_refused" {
  command = plan

  variables {
    name = "sg-network"
  }

  expect_failures = [var.name]
}

run "bad_name_refused" {
  command = plan

  variables {
    name = "acme network"
  }

  expect_failures = [var.name]
}

run "full_service_name_refused" {
  command = plan

  variables {
    additional_interface_endpoints = ["com.amazonaws.us-east-1.ec2"]
  }

  expect_failures = [var.additional_interface_endpoints]
}

run "s3_interface_endpoint_refused" {
  command = plan

  variables {
    additional_interface_endpoints = ["s3"]
  }

  expect_failures = [var.additional_interface_endpoints]
}

run "dotted_bucket_name_refused" {
  command = plan

  variables {
    flow_logs = { bucket_name = "acme.ci.flow-logs" }
  }

  expect_failures = [var.flow_logs]
}

run "short_retention_refused" {
  command = plan

  variables {
    flow_logs = { bucket_name = "acme-ci-flow-logs", retention_days = 30 }
  }

  expect_failures = [var.flow_logs]
}

run "wildcard_break_glass_refused" {
  command = plan

  variables {
    flow_logs = { bucket_name = "acme-ci-flow-logs", break_glass_principals = ["arn:aws:iam::123456789012:role/*"] }
  }

  expect_failures = [var.flow_logs]
}
