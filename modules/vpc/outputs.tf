output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "vpc_arn" {
  description = "ARN of the VPC."
  value       = aws_vpc.this.arn
}

output "vpc_cidr_block" {
  description = "IPv4 CIDR block of the VPC. Useful for callers writing security group rules scoped to VPC-internal traffic."
  value       = aws_vpc.this.cidr_block
}

output "default_security_group_id" {
  description = "ID of the VPC's default security group. It has been emptied of all rules and should not be attached to anything."
  value       = aws_default_security_group.this.id
}

output "internet_gateway_id" {
  description = "ID of the internet gateway, or null when no public tier was created."
  value       = try(aws_internet_gateway.this[0].id, null)
}

output "public_subnet_ids" {
  description = "Public subnet IDs, ordered by availability zone."
  value       = [for az in var.availability_zones : aws_subnet.public[az].id if contains(keys(aws_subnet.public), az)]
}

output "private_subnet_ids" {
  description = "Private subnet IDs, ordered by availability zone."
  value       = [for az in var.availability_zones : aws_subnet.private[az].id if contains(keys(aws_subnet.private), az)]
}

output "data_subnet_ids" {
  description = "Isolated data subnet IDs, ordered by availability zone. Pass these to an RDS subnet group or ElastiCache subnet group."
  value       = [for az in var.availability_zones : aws_subnet.data[az].id if contains(keys(aws_subnet.data), az)]
}

output "public_subnets_by_az" {
  description = "Map of availability zone to public subnet ID, for callers that need to place a resource in a specific zone."
  value       = { for az, subnet in aws_subnet.public : az => subnet.id }
}

output "private_subnets_by_az" {
  description = "Map of availability zone to private subnet ID."
  value       = { for az, subnet in aws_subnet.private : az => subnet.id }
}

output "data_subnets_by_az" {
  description = "Map of availability zone to data subnet ID."
  value       = { for az, subnet in aws_subnet.data : az => subnet.id }
}

output "public_route_table_id" {
  description = "ID of the shared public route table, or null when no public tier was created."
  value       = try(aws_route_table.public[0].id, null)
}

output "private_route_table_ids" {
  description = "Private route table IDs, one per availability zone."
  value       = [for rt in aws_route_table.private : rt.id]
}

output "data_route_table_ids" {
  description = "Data tier route table IDs, one per availability zone."
  value       = [for rt in aws_route_table.data : rt.id]
}

output "nat_gateway_ids" {
  description = "NAT gateway IDs. Empty when NAT is disabled, one entry when single_nat_gateway is true, otherwise one per availability zone."
  value       = [for ngw in aws_nat_gateway.this : ngw.id]
}

output "nat_public_ips" {
  description = "Elastic IPs of the NAT gateways. These are the source addresses the private tier presents to the internet, so they are what a third party would allowlist."
  value       = [for eip in aws_eip.nat : eip.public_ip]
}

output "availability_zones" {
  description = "Availability zones this VPC spans."
  value       = var.availability_zones
}

output "flow_logs_log_group_name" {
  description = "CloudWatch Logs group receiving VPC flow logs, or null when flow logs are disabled."
  value       = try(aws_cloudwatch_log_group.flow_logs[0].name, null)
}
