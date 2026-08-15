variable "name" {
  description = "Name prefix for the launch template, autoscaling group and scaling policies."
  type        = string
}

variable "ami_id" {
  description = "AMI to launch. Resolve this from an aws_ami data source in the caller rather than hardcoding an ID, which is region-specific and goes stale."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t3.small"
}

variable "subnet_ids" {
  description = "Subnets to launch into. Private subnets for an application tier."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups for the instances."
  type        = list(string)
}

variable "instance_profile_name" {
  description = "IAM instance profile name. Produced by the iam-role module with create_instance_profile = true."
  type        = string
}

variable "target_group_arns" {
  description = "Target groups to register instances with. When set, the ASG uses ELB health checks instead of EC2 health checks."
  type        = list(string)
  default     = []
}

# --- capacity --------------------------------------------------------------

variable "min_size" {
  description = "Minimum instance count. Production is required to be at least 2."
  type        = number
  default     = 2
}

variable "max_size" {
  description = "Maximum instance count. Must accommodate the instance refresh, which briefly runs above desired capacity."
  type        = number
  default     = 6
}

variable "desired_capacity" {
  description = "Starting instance count. Ignored on subsequent applies once a scaling policy is active."
  type        = number
  default     = 2
}

variable "is_production" {
  description = "Enables production interlocks: at least two instances, at least two availability zones, no spot."
  type        = bool
  default     = false
}

# --- storage ---------------------------------------------------------------

variable "root_device_name" {
  description = "Root device name. /dev/xvda for Amazon Linux, /dev/sda1 for most Ubuntu AMIs. Check the AMI; a mismatch adds a second volume instead of resizing the root."
  type        = string
  default     = "/dev/xvda"
}

variable "root_volume_size" {
  description = "Root volume size in GiB."
  type        = number
  default     = 20
}

variable "root_volume_throughput" {
  description = "gp3 throughput in MiB/s."
  type        = number
  default     = 125
}

variable "root_volume_iops" {
  description = "gp3 provisioned IOPS."
  type        = number
  default     = 3000
}

variable "kms_key_arn" {
  description = "KMS key for volume encryption. Null uses the AWS-managed EBS key. Encryption is always on either way."
  type        = string
  default     = null
}

# --- behaviour -------------------------------------------------------------

variable "user_data" {
  description = <<-EOT
    Plain-text user data; base64 encoding is handled by the module.

    Keep it small. User data that installs and configures a whole application makes boot
    slow and failure-prone; baking the AMI is the better answer once the shape stabilises.
    Never put a secret here — user data is readable from the instance metadata service by
    anything running on the instance.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.user_data == null || length(var.user_data) <= 16384
    error_message = "EC2 limits user data to 16 KB after encoding."
  }
}

variable "metadata_hop_limit" {
  description = "IMDS hop limit. 1 prevents a container on the host from reaching instance metadata. Raise to 2 only if containers legitimately need IAM credentials from IMDS."
  type        = number
  default     = 1

  validation {
    condition     = var.metadata_hop_limit >= 1 && var.metadata_hop_limit <= 64
    error_message = "metadata_hop_limit must be between 1 and 64."
  }
}

variable "detailed_monitoring" {
  description = "One-minute CloudWatch metrics instead of five-minute. Costs a few cents per instance per month and makes short spikes visible."
  type        = bool
  default     = true
}

variable "use_spot" {
  description = "Use spot instances. Refused when is_production is true."
  type        = bool
  default     = false
}

variable "health_check_grace_period" {
  description = "Seconds after launch before health checks count. Must exceed the application's cold start, or instances are killed while still booting."
  type        = number
  default     = 120
}

variable "wait_for_capacity_timeout" {
  description = "How long terraform apply waits for instances to become healthy. Set \"0\" to skip waiting."
  type        = string
  default     = "10m"
}

variable "refresh_min_healthy_percentage" {
  description = "Percentage of capacity that must stay healthy during an instance refresh. 100 needs headroom in max_size to launch replacements first."
  type        = number
  default     = 90

  validation {
    condition     = var.refresh_min_healthy_percentage >= 0 && var.refresh_min_healthy_percentage <= 100
    error_message = "refresh_min_healthy_percentage must be between 0 and 100."
  }
}

# --- scaling ---------------------------------------------------------------

variable "enable_cpu_scaling" {
  description = "Target-track average CPU utilisation."
  type        = bool
  default     = true
}

variable "cpu_target_value" {
  description = "CPU percentage to hold. Too high leaves no headroom for a spike while new instances boot; 50-70 is usually right."
  type        = number
  default     = 60
}

variable "enable_request_scaling" {
  description = "Also target-track requests per target. Better than CPU for an I/O-bound service, where CPU stays flat while latency climbs."
  type        = bool
  default     = false
}

variable "alb_target_group_label" {
  description = "Resource label for ALBRequestCountPerTarget, formatted as app/<alb-arn-suffix>/targetgroup/<tg-arn-suffix>. Build it from the alb module outputs."
  type        = string
  default     = null
}

variable "requests_per_target_target_value" {
  description = "Requests per target per minute to hold."
  type        = number
  default     = 1000
}

variable "disable_scale_in" {
  description = "Scale out but never in. Occasionally correct for a tier where removing capacity is riskier than paying for it."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to the ASG, instances, volumes and network interfaces."
  type        = map(string)
  default     = {}
}
