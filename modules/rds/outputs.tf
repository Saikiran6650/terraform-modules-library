output "db_instance_identifier" {
  description = "Instance identifier. Used as the DBInstanceIdentifier dimension in CloudWatch."
  value       = aws_db_instance.this.identifier
}

output "db_instance_arn" {
  description = "ARN of the instance."
  value       = aws_db_instance.this.arn
}

output "db_instance_endpoint" {
  description = "Connection endpoint, host:port."
  value       = aws_db_instance.this.endpoint
}

output "db_instance_address" {
  description = "Hostname only, without the port."
  value       = aws_db_instance.this.address
}

output "db_instance_port" {
  description = "Port the instance listens on."
  value       = aws_db_instance.this.port
}

output "db_instance_resource_id" {
  description = <<-EOT
    Stable resource ID (dbu-XXXX). This is what an IAM database authentication policy must
    reference — not the identifier, which can be reused after deletion:

      arn:aws:rds-db:<region>:<account>:dbuser:<resource_id>/<db_username>
  EOT
  value       = aws_db_instance.this.resource_id
}

output "database_name" {
  description = "Name of the initial database."
  value       = aws_db_instance.this.db_name
}

output "master_username" {
  description = "Master username."
  value       = aws_db_instance.this.username
}

output "master_user_secret_arn" {
  description = <<-EOT
    Secrets Manager secret holding the RDS-managed master password, or null when
    manage_master_user_password is false.

    Grant the application's IAM role secretsmanager:GetSecretValue on this ARN. The password
    itself never passes through Terraform.
  EOT
  value       = try(aws_db_instance.this.master_user_secret[0].secret_arn, null)
}

output "db_subnet_group_name" {
  description = "Name of the subnet group."
  value       = aws_db_subnet_group.this.name
}

output "parameter_group_name" {
  description = "Name of the parameter group."
  value       = aws_db_parameter_group.this.name
}

output "monitoring_role_arn" {
  description = "Enhanced monitoring role ARN, whether created here or supplied."
  value       = local.create_monitoring_role ? aws_iam_role.monitoring[0].arn : var.monitoring_role_arn
}
