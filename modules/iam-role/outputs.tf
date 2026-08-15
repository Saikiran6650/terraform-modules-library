output "role_arn" {
  description = "ARN of the role. Pass this to anything that needs to reference or assume it."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the role."
  value       = aws_iam_role.this.name
}

output "role_id" {
  description = "Stable unique ID of the role. Use this in policy conditions rather than the name, which can be reused after deletion."
  value       = aws_iam_role.this.unique_id
}

output "instance_profile_name" {
  description = "Instance profile name, or null when one was not created. This is what an EC2 launch template needs."
  value       = try(aws_iam_instance_profile.this[0].name, null)
}

output "instance_profile_arn" {
  description = "Instance profile ARN, or null when one was not created."
  value       = try(aws_iam_instance_profile.this[0].arn, null)
}

output "assume_role_policy_json" {
  description = "The rendered trust policy. Useful for asserting the trust in a test rather than trusting it by inspection."
  value       = data.aws_iam_policy_document.assume_role.json
}
