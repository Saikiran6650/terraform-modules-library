variable "name" {
  description = "DB instance identifier. Also names the subnet group and parameter group."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,61}[a-z0-9]$", var.name))
    error_message = "The identifier must start with a letter, contain only lowercase alphanumerics and hyphens, and not end with a hyphen."
  }
}

variable "is_production" {
  description = "Enables production interlocks: Multi-AZ, 7+ days of backups, deletion protection, and a final snapshot."
  type        = bool
  default     = false
}

# --- engine ----------------------------------------------------------------

variable "engine" {
  description = "Database engine."
  type        = string
  default     = "postgres"
}

variable "engine_version" {
  description = "Engine version. Pin the major version; leave the minor to auto_minor_version_upgrade."
  type        = string
  default     = "16.4"
}

variable "parameter_group_family" {
  description = "Parameter group family, e.g. postgres16 or mysql8.0. Must match the engine version."
  type        = string
  default     = "postgres16"
}

variable "parameters" {
  description = <<-EOT
    Parameter overrides.

    apply_method is "immediate" for dynamic parameters and "pending-reboot" for static ones.
    Setting a static parameter to "immediate" fails the apply, which is the usual first
    surprise when tuning a database in Terraform.
  EOT

  type = list(object({
    name         = string
    value        = string
    apply_method = optional(string, "immediate")
  }))

  default = []
}

variable "instance_class" {
  description = "Instance class. db.t4g.micro and db.t4g.small are Graviton and noticeably cheaper than the equivalent x86 classes."
  type        = string
  default     = "db.t4g.small"
}

variable "port" {
  description = "Port to listen on. 5432 for PostgreSQL, 3306 for MySQL."
  type        = number
  default     = 5432
}

# --- storage ---------------------------------------------------------------

variable "allocated_storage" {
  description = "Initial storage in GiB."
  type        = number
  default     = 20

  validation {
    condition     = var.allocated_storage >= 20
    error_message = "RDS requires at least 20 GiB."
  }
}

variable "max_allocated_storage" {
  description = "Ceiling for storage autoscaling in GiB. Null disables autoscaling, which means a full disk is an outage rather than a bill."
  type        = number
  default     = 100
}

variable "storage_type" {
  description = "gp3 is the current general-purpose type and is cheaper than gp2 at the same performance."
  type        = string
  default     = "gp3"
}

variable "kms_key_arn" {
  description = "KMS key for storage encryption. Null uses the AWS-managed RDS key. Encryption is always enabled either way."
  type        = string
  default     = null
}

# --- credentials -----------------------------------------------------------

variable "database_name" {
  description = "Name of the initial database."
  type        = string
}

variable "master_username" {
  description = "Master username. Avoid 'admin' and 'root', which are reserved by some engines."
  type        = string
  default     = "dbadmin"

  validation {
    condition     = !contains(["admin", "root", "postgres", "rdsadmin"], lower(var.master_username))
    error_message = "That username is reserved by one or more RDS engines. Choose another."
  }
}

variable "manage_master_user_password" {
  description = <<-EOT
    Let RDS generate the master password, store it in Secrets Manager and rotate it.

    Strongly preferred. The alternative puts the password in Terraform state in plaintext,
    in shell history, and usually in a tfvars file that eventually gets committed.
  EOT
  type        = bool
  default     = true
}

variable "master_password" {
  description = "Master password, used only when manage_master_user_password is false. Never commit this."
  type        = string
  default     = null
  sensitive   = true
}

variable "master_password_kms_key_arn" {
  description = "KMS key encrypting the managed master password secret. Null uses the AWS-managed Secrets Manager key."
  type        = string
  default     = null
}

variable "iam_database_authentication_enabled" {
  description = "Allow connecting with a short-lived IAM token instead of a password. The correct end state for application access."
  type        = bool
  default     = true
}

# --- networking ------------------------------------------------------------

variable "subnet_ids" {
  description = "Subnets for the DB subnet group. Use the isolated data tier. Two or more availability zones required."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups. Should permit the database port from the application tier's security group only."
  type        = list(string)
}

# --- availability ----------------------------------------------------------

variable "multi_az" {
  description = "Synchronous standby in a second availability zone with automatic failover. Roughly doubles instance cost. Required for production."
  type        = bool
  default     = false
}

# --- backup ----------------------------------------------------------------

variable "backup_retention_period" {
  description = "Days of automated backups. Also the point-in-time recovery window. 0 disables backups entirely."
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_period >= 0 && var.backup_retention_period <= 35
    error_message = "backup_retention_period must be between 0 and 35 days."
  }
}

variable "backup_window" {
  description = "Daily backup window in UTC, format hh:mm-hh:mm. Must not overlap the maintenance window."
  type        = string
  default     = "03:00-04:00"
}

variable "maintenance_window" {
  description = "Weekly maintenance window in UTC, format ddd:hh:mm-ddd:hh:mm."
  type        = string
  default     = "sun:04:30-sun:05:30"
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on delete. Refused in production — this is what turns an accidental destroy into permanent data loss."
  type        = bool
  default     = false
}

variable "delete_automated_backups" {
  description = "Delete automated backups when the instance is deleted."
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Block deletion of the instance. Required in production."
  type        = bool
  default     = false
}

# --- observability ---------------------------------------------------------

variable "enabled_cloudwatch_logs_exports" {
  description = "Log types to ship to CloudWatch. postgresql and upgrade for PostgreSQL; error, general and slowquery for MySQL."
  type        = list(string)
  default     = ["postgresql", "upgrade"]
}

variable "performance_insights_enabled" {
  description = "Query-level performance data. Free at 7 days retention and the fastest route to finding a slow query."
  type        = bool
  default     = true
}

variable "performance_insights_retention_period" {
  description = "Days of Performance Insights retention. 7 is free; 731 and other values are billed."
  type        = number
  default     = 7
}

variable "monitoring_interval" {
  description = "Enhanced monitoring interval in seconds: 0, 1, 5, 10, 15, 30 or 60. 0 disables. Non-zero creates an IAM role unless one is supplied."
  type        = number
  default     = 60

  validation {
    condition     = contains([0, 1, 5, 10, 15, 30, 60], var.monitoring_interval)
    error_message = "monitoring_interval must be one of 0, 1, 5, 10, 15, 30, 60."
  }
}

variable "monitoring_role_arn" {
  description = "Existing enhanced monitoring role. Null creates one when monitoring_interval > 0."
  type        = string
  default     = null
}

variable "create_alarms" {
  description = "Create CloudWatch alarms for low free storage and sustained high CPU."
  type        = bool
  default     = true
}

variable "free_storage_alarm_threshold_bytes" {
  description = "Free storage alarm threshold in bytes. Default is 2 GiB."
  type        = number
  default     = 2147483648
}

variable "alarm_sns_topic_arns" {
  description = "SNS topics to notify on alarm. An alarm with no action is a dashboard decoration."
  type        = list(string)
  default     = []
}

# --- maintenance -----------------------------------------------------------

variable "auto_minor_version_upgrade" {
  description = "Apply minor engine upgrades during the maintenance window. Leave on; minor versions are where security fixes ship."
  type        = bool
  default     = true
}

variable "apply_immediately" {
  description = "Apply modifications immediately rather than in the maintenance window. Some changes cause a restart, so leave off in production."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
