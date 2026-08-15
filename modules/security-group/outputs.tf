output "security_group_id" {
  description = "ID of the security group. Pass this to other modules' source/destination rule fields to chain tiers."
  value       = aws_security_group.this.id
}

output "security_group_arn" {
  description = "ARN of the security group."
  value       = aws_security_group.this.arn
}

output "security_group_name" {
  description = "Name of the security group."
  value       = aws_security_group.this.name
}

output "ingress_rule_ids" {
  description = "Map of rule name to security group rule ID, for inbound rules."
  value       = { for name, rule in aws_vpc_security_group_ingress_rule.this : name => rule.security_group_rule_id }
}

output "egress_rule_ids" {
  description = "Map of rule name to security group rule ID, for outbound rules."
  value       = { for name, rule in aws_vpc_security_group_egress_rule.this : name => rule.security_group_rule_id }
}
