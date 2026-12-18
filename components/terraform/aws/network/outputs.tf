output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "The VPC's IPv4 range."
  value       = aws_vpc.this.cidr_block
}

output "zones" {
  description = "Availability zones in use, in order."
  value       = keys(local.zones)
}

output "node_subnet_ids" {
  description = "Private subnets for nodes, pods and internal load balancers, one per zone, in the order of `zones`."
  value       = [for z in keys(local.zones) : aws_subnet.node[z].id]
}

output "endpoint_subnet_ids" {
  description = "Private subnets for VPC endpoints, one per zone, in the order of `zones`."
  value       = [for z in keys(local.zones) : aws_subnet.endpoint[z].id]
}

output "node_route_table_ids" {
  description = "Route tables of the node subnets, one per zone, in the order of `zones`, for routes the adopter adds."
  value       = [for z in keys(local.zones) : aws_route_table.node[z].id]
}

output "nat_public_ips" {
  description = "The NAT gateways' public addresses, for the allowlists of services the cluster calls. Empty with egress.next_hop."
  value       = [for z in keys(local.nat_zones) : aws_eip.nat[z].public_ip]
}

output "s3_endpoint_id" {
  description = "ID of the S3 gateway endpoint."
  value       = aws_vpc_endpoint.s3.id
}

output "flow_logs_bucket" {
  description = "Name of the flow logs' bucket."
  value       = aws_s3_bucket.flow_logs.id
}

output "flow_logs_kms_key_arn" {
  description = "ARN of the key that encrypts the flow logs; their readers need kms:Decrypt on it."
  value       = aws_kms_key.flow_logs.arn
}
