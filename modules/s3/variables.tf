variable "bucket_name" {
  description = "Globally unique bucket name. S3 names are shared across every AWS account, so include something account-specific."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket_name))
    error_message = "Bucket names must be 3-63 characters, lowercase alphanumeric, hyphens or dots, and must not start or end with a separator."
  }

  validation {
    condition     = !can(regex("\\.\\.|^xn--|-s3alias$", var.bucket_name))
    error_message = "Bucket names must not contain consecutive dots, start with xn--, or end with -s3alias."
  }
}

variable "versioning_enabled" {
  description = "Keep previous object versions. The practical defence against an accidental overwrite or delete, and a prerequisite for most ransomware recovery stories."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = <<-EOT
    Customer-managed KMS key for encryption at rest. When null, SSE-S3 (AES256) is used.

    SSE-KMS adds per-request charges and an audit trail in CloudTrail, plus the ability to
    deny access at the key rather than the bucket. SSE-S3 is free and sufficient when the
    threat model does not include an attacker with bucket-level IAM access.
  EOT
  type        = string
  default     = null
}

variable "deny_unencrypted_uploads" {
  description = "Reject PutObject requests that specify an encryption header other than the bucket default. Requests specifying none are unaffected."
  type        = bool
  default     = true
}

variable "lifecycle_rules" {
  description = <<-EOT
    Lifecycle rules. Every rule also gets a 7-day abort for incomplete multipart uploads,
    which are otherwise billed as storage indefinitely and are invisible in the console.

    Example:
      [{
        id                                 = "archive-old-logs"
        prefix                             = "logs/"
        transition_days                    = 30
        transition_storage_class           = "STANDARD_IA"
        expiration_days                    = 365
        noncurrent_version_expiration_days = 90
      }]
  EOT

  type = list(object({
    id                                 = string
    enabled                            = optional(bool, true)
    prefix                             = optional(string, "")
    transition_days                    = optional(number)
    transition_storage_class           = optional(string, "STANDARD_IA")
    expiration_days                    = optional(number)
    noncurrent_version_expiration_days = optional(number)
  }))

  default = []

  validation {
    condition     = length(var.lifecycle_rules) == length(distinct([for r in var.lifecycle_rules : r.id]))
    error_message = "Lifecycle rule ids must be unique."
  }

  validation {
    condition = alltrue([
      for r in var.lifecycle_rules :
      r.transition_days == null || r.expiration_days == null || r.expiration_days > r.transition_days
    ])
    error_message = "expiration_days must be greater than transition_days, otherwise objects expire before they can transition."
  }
}

variable "logging_target_bucket" {
  description = "Bucket to receive server access logs. Must not be this bucket."
  type        = string
  default     = null
}

variable "logging_target_prefix" {
  description = "Key prefix for access logs. Defaults to the bucket name followed by a slash."
  type        = string
  default     = null
}

variable "additional_policy_statements" {
  description = <<-EOT
    Extra bucket policy statements, merged with the TLS and encryption denies this module
    always applies. Use for cross-account reads or service principal grants.
  EOT

  type = list(object({
    sid                   = string
    effect                = string
    actions               = list(string)
    resources             = list(string)
    principal_type        = string
    principal_identifiers = list(string)
  }))

  default = []
}

variable "force_destroy" {
  description = "Allow `terraform destroy` to delete a non-empty bucket. Refused when is_production is true."
  type        = bool
  default     = false
}

variable "is_production" {
  description = "Marks the bucket as production, which blocks force_destroy. A cheap interlock against a destroy in the wrong directory."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to the bucket."
  type        = map(string)
  default     = {}
}
