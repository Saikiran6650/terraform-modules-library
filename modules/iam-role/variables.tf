variable "name" {
  description = "Role name. Also used for the instance profile when one is created."
  type        = string
}

variable "description" {
  description = "What this role is for and who is expected to assume it."
  type        = string

  validation {
    condition     = length(trimspace(var.description)) > 0
    error_message = "A description is required. Roles outlive the person who created them."
  }
}

variable "path" {
  description = "IAM path. Useful for scoping other policies with a wildcard, e.g. /service-roles/."
  type        = string
  default     = "/"
}

# --- trust -----------------------------------------------------------------

variable "trusted_services" {
  description = "AWS service principals allowed to assume this role, e.g. [\"ec2.amazonaws.com\"]."
  type        = list(string)
  default     = []
}

variable "restrict_service_trust_to_account" {
  description = <<-EOT
    Add an aws:SourceAccount condition to the service trust, restricting it to this account.
    Defends against the confused-deputy pattern where a service in another account asks the
    same AWS service to assume this role. Costs nothing; leave on unless a cross-account
    service integration genuinely requires otherwise.
  EOT
  type        = bool
  default     = true
}

variable "trusted_role_arns" {
  description = "IAM principal ARNs allowed to assume this role."
  type        = list(string)
  default     = []
}

variable "external_id" {
  description = "Required sts:ExternalId when a third party assumes this role. Set this for any cross-account trust you do not control both ends of."
  type        = string
  default     = null
}

variable "require_mfa" {
  description = "Require MFA for principal-based assumption. Appropriate for human roles, not for automation."
  type        = bool
  default     = false
}

variable "oidc_provider_arn" {
  description = "OIDC provider ARN for web identity federation, such as an EKS cluster provider or GitHub Actions."
  type        = string
  default     = null
}

variable "oidc_provider_host" {
  description = <<-EOT
    Hostname of the OIDC issuer, used to build the condition keys.
    EKS:            oidc.eks.<region>.amazonaws.com/id/<id>
    GitHub Actions: token.actions.githubusercontent.com
  EOT
  type        = string
  default     = null
}

variable "oidc_subjects" {
  description = <<-EOT
    Exact `sub` claims permitted. Matched with StringEquals, never StringLike.

    EKS IRSA:       ["system:serviceaccount:<namespace>:<serviceaccount>"]
    GitHub Actions: ["repo:<owner>/<repo>:ref:refs/heads/main"]

    A wildcard here is the most common IRSA misconfiguration: it grants the role to every
    service account in the cluster.
  EOT
  type        = list(string)
  default     = []
}

variable "oidc_audiences" {
  description = "Permitted `aud` claims. For EKS IRSA this is [\"sts.amazonaws.com\"]."
  type        = list(string)
  default     = ["sts.amazonaws.com"]
}

# --- permissions -----------------------------------------------------------

variable "inline_policies" {
  description = <<-EOT
    Inline policies as a map of policy name to JSON document. Build the JSON with an
    `aws_iam_policy_document` data source rather than a heredoc, so it is syntax-checked.

    Inline policies are deleted with the role, so they cannot be orphaned. Use them for
    permissions that exist only to serve this role.
  EOT
  type        = map(string)
  default     = {}
}

variable "managed_policy_arns" {
  description = "Managed policy ARNs to attach. Use for permissions shared across several roles."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.managed_policy_arns, "arn:aws:iam::aws:policy/AdministratorAccess")
    error_message = "AdministratorAccess is refused by this module. If a role genuinely needs it, attach it explicitly outside the module so the decision is visible in review."
  }
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary. Caps what this role can ever be granted, including by future attachments."
  type        = string
  default     = null
}

variable "max_session_duration" {
  description = "Maximum session length in seconds. Shorter is better; the default is the AWS minimum."
  type        = number
  default     = 3600

  validation {
    condition     = var.max_session_duration >= 3600 && var.max_session_duration <= 43200
    error_message = "max_session_duration must be between 3600 and 43200 seconds."
  }
}

variable "create_instance_profile" {
  description = "Create an instance profile wrapping this role. Required to attach a role to an EC2 instance."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to the role and instance profile."
  type        = map(string)
  default     = {}
}
