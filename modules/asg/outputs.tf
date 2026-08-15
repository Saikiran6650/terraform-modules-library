output "autoscaling_group_name" {
  description = "Name of the autoscaling group. Used as the AutoScalingGroupName dimension in CloudWatch."
  value       = aws_autoscaling_group.this.name
}

output "autoscaling_group_arn" {
  description = "ARN of the autoscaling group."
  value       = aws_autoscaling_group.this.arn
}

output "launch_template_id" {
  description = "ID of the launch template."
  value       = aws_launch_template.this.id
}

output "launch_template_latest_version" {
  description = "Latest launch template version. A change here is what triggers an instance refresh."
  value       = aws_launch_template.this.latest_version
}

output "cpu_scaling_policy_arn" {
  description = "ARN of the CPU target-tracking policy, or null when disabled."
  value       = try(aws_autoscaling_policy.cpu_target_tracking[0].arn, null)
}

output "request_scaling_policy_arn" {
  description = "ARN of the request-rate target-tracking policy, or null when disabled."
  value       = try(aws_autoscaling_policy.request_count_tracking[0].arn, null)
}
