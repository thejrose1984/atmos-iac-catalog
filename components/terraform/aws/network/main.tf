# A private network for AWS (ADR 0001, D2, D11, D14; docs/networking.md): a VPC
# with private subnets for nodes and for endpoints in each zone, one NAT
# gateway per zone (or the adopter's own next hop), private access to AWS
# services, and flow logs.
#
# What can't be weakened from a stack is fixed here: the default security
# group allows nothing, every packet is logged, no subnet hands out public
# addresses or is tagged for internet-facing load balancers, and only the NAT
# gateways have public IPs. Flow logs and their bucket: flow_logs.tf.

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

# Not filtered by `state`: a zone AWS reports as impaired would drop out, and
# the plan would move its subnets in the middle of the outage.
data "aws_availability_zones" "this" {
  # Regular zones only: no Local Zones or Wavelength Zones.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }

  # EKS can't place a control plane in these zones.
  exclude_zone_ids = ["use1-az3", "usw1-az2", "cac1-az3"]

  lifecycle {
    # Here, not in variables.tf: zone_count's block is a copy of the shared one.
    precondition {
      condition     = contains([1, 2, 3, 4, 5, 6], var.zone_count)
      error_message = "zone_count must be a whole number from 1 to 6: the address plan has room for six zones."
    }

    postcondition {
      condition     = length(self.names) >= var.zone_count
      error_message = "This region has fewer usable availability zones than zone_count; choose another region (D11 needs three zones) or lower zone_count."
    }
  }
}

locals {
  # Zone name -> index. The index picks the zone's address ranges, so adding a
  # zone never moves another zone's subnets.
  zones = { for i, z in slice(sort(data.aws_availability_zones.this.names), 0, min(var.zone_count, length(data.aws_availability_zones.this.names))) : z => i }

  # The address plan (docs/networking.md): the VPC range in eighths. Eighths 0
  # to 5 are the zones' node subnets, 6 is left free, and 7 is split the same
  # way into the zones' endpoint subnets, with its last eighth for NAT.
  endpoint_block = cidrsubnet(var.vpc_cidr, 3, 7)
  nat_block      = cidrsubnet(local.endpoint_block, 3, 7)

  # How private subnets reach what isn't in the VPC: NAT, unless the stack
  # names its own next hop.
  transit_gateway_id = var.egress.next_hop.transit_gateway_id
  firewall_endpoints = var.egress.next_hop.vpc_endpoint_ids
  use_nat            = local.transit_gateway_id == null && length(local.firewall_endpoints) == 0
  nat_zones          = local.use_nat ? local.zones : {}
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # private DNS names of the VPC endpoints need both

  tags = merge(var.tags, { Name = var.name })
}

# Rules set to empty lists, not left out: left out, they'd be unknown in the
# plan, and the plan rule couldn't tell that the group allows nothing.
resource "aws_default_security_group" "this" {
  vpc_id  = aws_vpc.this.id
  ingress = []
  egress  = []

  tags = merge(var.tags, { Name = "${var.name}-default-deny-all" })
}

# --- Subnets ---------------------------------------------------------------

resource "aws_subnet" "node" {
  for_each = local.zones

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = cidrsubnet(var.vpc_cidr, 3, each.value)
  map_public_ip_on_launch = false

  # Internal load balancers only: no kubernetes.io/role/elb tag anywhere (D14).
  tags = merge(var.tags, {
    Name                              = "${var.name}-node-${each.key}"
    "kubernetes.io/role/internal-elb" = "1"
  })
}

resource "aws_subnet" "endpoint" {
  for_each = local.zones

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = cidrsubnet(local.endpoint_block, 3, each.value)
  map_public_ip_on_launch = false

  tags = merge(var.tags, { Name = "${var.name}-endpoint-${each.key}" })
}

# Holds the zone's NAT gateway and nothing else.
resource "aws_subnet" "nat" {
  for_each = local.nat_zones

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = cidrsubnet(local.nat_block, 3, each.value)
  map_public_ip_on_launch = false

  tags = merge(var.tags, { Name = "${var.name}-nat-${each.key}" })
}

# --- Egress: one NAT gateway per zone (D11) ----------------------------------

resource "aws_internet_gateway" "this" {
  count = local.use_nat ? 1 : 0

  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = var.name })
}

resource "aws_route_table" "nat" {
  count = local.use_nat ? 1 : 0

  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.name}-nat" })
}

resource "aws_route" "internet" {
  count = local.use_nat ? 1 : 0

  route_table_id         = aws_route_table.nat[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this[0].id
}

resource "aws_route_table_association" "nat" {
  for_each = local.nat_zones

  subnet_id      = aws_subnet.nat[each.key].id
  route_table_id = aws_route_table.nat[0].id
}

resource "aws_eip" "nat" {
  for_each = local.nat_zones

  domain = "vpc"
  tags   = merge(var.tags, { Name = "${var.name}-nat-${each.key}" })

  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  for_each = local.nat_zones

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.nat[each.key].id

  tags = merge(var.tags, { Name = "${var.name}-${each.key}" })

  depends_on = [aws_route.internet]
}

# --- Egress: the adopter's next hop (D11) ------------------------------------

# In the endpoint subnets, so the attachment spans every zone.
resource "aws_ec2_transit_gateway_vpc_attachment" "egress" {
  count = local.transit_gateway_id == null ? 0 : 1

  transit_gateway_id = local.transit_gateway_id
  vpc_id             = aws_vpc.this.id
  subnet_ids         = [for z in keys(local.zones) : aws_subnet.endpoint[z].id]

  tags = merge(var.tags, { Name = var.name })
}

# --- Private routing ---------------------------------------------------------

# One table per zone, so a zone's nodes leave through that zone's own gateway.
resource "aws_route_table" "node" {
  for_each = local.zones

  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.name}-node-${each.key}" })

  lifecycle {
    precondition {
      condition     = length(local.firewall_endpoints) == 0 || toset(keys(local.firewall_endpoints)) == toset(keys(local.zones))
      error_message = "egress.next_hop.vpc_endpoint_ids must name one endpoint for each zone in use (${join(", ", keys(local.zones))}), so egress survives the loss of a zone (D11)."
    }
  }
}

resource "aws_route_table_association" "node" {
  for_each = local.zones

  subnet_id      = aws_subnet.node[each.key].id
  route_table_id = aws_route_table.node[each.key].id
}

resource "aws_route" "egress" {
  for_each = local.zones

  route_table_id         = aws_route_table.node[each.key].id
  destination_cidr_block = "0.0.0.0/0"

  nat_gateway_id     = local.use_nat ? aws_nat_gateway.this[each.key].id : null
  transit_gateway_id = local.transit_gateway_id
  vpc_endpoint_id    = lookup(local.firewall_endpoints, each.key, null)

  # The transit gateway refuses a route from a VPC that isn't attached yet.
  depends_on = [aws_ec2_transit_gateway_vpc_attachment.egress]
}

# Endpoint subnets have no default route: nothing in them starts connections.
resource "aws_route_table" "endpoint" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.name}-endpoint" })
}

resource "aws_route_table_association" "endpoint" {
  for_each = local.zones

  subnet_id      = aws_subnet.endpoint[each.key].id
  route_table_id = aws_route_table.endpoint.id
}

# --- Private access to AWS services (D11, D14) --------------------------------

resource "aws_security_group" "endpoints" {
  name        = "${var.name}-endpoints"
  description = "HTTPS from this VPC to the AWS service endpoints"
  vpc_id      = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name}-endpoints" })
}

# No egress rule: an endpoint only answers.
resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  security_group_id = aws_security_group.endpoints.id
  description       = "HTTPS from this VPC"
  cidr_ipv4         = aws_vpc.this.cidr_block
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443

  tags = var.tags
}

# Free, and the path the bucket policies accept (aws:VpceAccount, D14).
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  vpc_endpoint_type = "Gateway"
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  route_table_ids   = concat([for z in keys(local.zones) : aws_route_table.node[z].id], [aws_route_table.endpoint.id])

  tags = merge(var.tags, { Name = "${var.name}-s3" })
}

resource "aws_vpc_endpoint" "interface" {
  for_each = setunion(["ecr.api", "ecr.dkr", "kms", "logs", "sts"], var.additional_interface_endpoints)

  vpc_id              = aws_vpc.this.id
  vpc_endpoint_type   = "Interface"
  service_name        = "com.amazonaws.${data.aws_region.current.region}.${each.key}"
  subnet_ids          = [for z in keys(local.zones) : aws_subnet.endpoint[z].id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true

  tags = merge(var.tags, { Name = "${var.name}-${each.key}" })
}
