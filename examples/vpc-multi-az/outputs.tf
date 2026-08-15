output "vpc_id" {
  description = "ID of the example VPC."
  value       = module.vpc.vpc_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs, ordered by availability zone."
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs, ordered by availability zone."
  value       = module.vpc.private_subnet_ids
}

output "data_subnet_ids" {
  description = "Isolated data subnet IDs, ordered by availability zone."
  value       = module.vpc.data_subnet_ids
}

output "nat_public_ips" {
  description = "Source addresses the private tier presents to the internet."
  value       = module.vpc.nat_public_ips
}
