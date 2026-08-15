variable "cluster_name" {
  description = "Cluster name. Prefixes the IAM roles, log group and node groups."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9-]{0,99}$", var.cluster_name))
    error_message = "Cluster names must start with a letter and contain only alphanumerics and hyphens."
  }
}

variable "kubernetes_version" {
  description = <<-EOT
    Kubernetes minor version, e.g. "1.31".

    EKS supports roughly 14 months of standard support per version, then charges extended
    support fees. Pin the minor version and upgrade deliberately; leaving it unset means
    AWS chooses, and the choice changes under you.
  EOT
  type        = string
  default     = "1.31"

  validation {
    condition     = can(regex("^1\\.(2[5-9]|3[0-9])$", var.kubernetes_version))
    error_message = "Specify a supported minor version such as 1.31. Do not include a patch version."
  }
}

variable "is_production" {
  description = "Enables production interlocks: no public API endpoint open to the world, minimum node counts for spot groups."
  type        = bool
  default     = false
}

# --- networking ------------------------------------------------------------

variable "subnet_ids" {
  description = <<-EOT
    Subnets for the control plane's cross-account ENIs. Two or more availability zones.

    Private subnets are correct here. The control plane itself is managed by AWS; these
    ENIs are how it reaches nodes and webhooks inside the VPC.
  EOT
  type        = list(string)
}

variable "node_subnet_ids" {
  description = "Default subnets for node groups. Private subnets — nodes should not have public IPs."
  type        = list(string)
}

variable "endpoint_public_access" {
  description = <<-EOT
    Expose the Kubernetes API to the internet.

    Turning this off is more secure and has a real operational cost: kubectl and CI must
    reach the API through a VPN, Direct Connect, or a bastion inside the VPC. Choose it
    deliberately rather than inheriting it.
  EOT
  type        = bool
  default     = true
}

variable "public_access_cidrs" {
  description = "CIDR blocks permitted to reach the public API endpoint. Refused as 0.0.0.0/0 when is_production is true."
  type        = list(string)
  default     = []
}

variable "additional_security_group_ids" {
  description = "Extra security groups for the control plane ENIs."
  type        = list(string)
  default     = []
}

variable "node_security_group_ids" {
  description = "Extra security groups for nodes, beyond the cluster security group EKS creates."
  type        = list(string)
  default     = []
}

# --- access ----------------------------------------------------------------

variable "authentication_mode" {
  description = <<-EOT
    API, API_AND_CONFIG_MAP, or CONFIG_MAP.

    Prefer API. The aws-auth ConfigMap has no audit trail, no IAM integration, and a single
    malformed edit locks every operator out of the cluster with no recovery path short of
    recreating it. API_AND_CONFIG_MAP exists for migrating an existing cluster.
  EOT
  type        = string
  default     = "API"

  validation {
    condition     = contains(["API", "API_AND_CONFIG_MAP", "CONFIG_MAP"], var.authentication_mode)
    error_message = "authentication_mode must be API, API_AND_CONFIG_MAP or CONFIG_MAP."
  }
}

variable "bootstrap_cluster_creator_admin_permissions" {
  description = <<-EOT
    Grant cluster-admin to whichever identity runs the apply.

    Off by default: in CI that identity is a pipeline role, and silently making the pipeline
    a cluster admin is not a decision to take implicitly. Grant access explicitly through
    access_entries instead.
  EOT
  type        = bool
  default     = false
}

variable "access_entries" {
  description = <<-EOT
    IAM principals granted access to the cluster, replacing the aws-auth ConfigMap.

    Example:
      {
        platform_admins = {
          principal_arn = "arn:aws:iam::123456789012:role/platform-admin"
          policy_associations = [{
            policy_arn        = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
            access_scope_type = "cluster"
          }]
        }
        app_team = {
          principal_arn = "arn:aws:iam::123456789012:role/app-team"
          policy_associations = [{
            policy_arn        = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"
            access_scope_type = "namespace"
            namespaces        = ["orders"]
          }]
        }
      }
  EOT

  type = map(object({
    principal_arn     = string
    kubernetes_groups = optional(list(string), [])
    policy_associations = optional(list(object({
      policy_arn        = string
      access_scope_type = optional(string, "cluster")
      namespaces        = optional(list(string), [])
    })), [])
  }))

  default = {}

  validation {
    condition = alltrue([
      for entry in values(var.access_entries) : alltrue([
        for policy in entry.policy_associations :
        policy.access_scope_type != "namespace" || length(policy.namespaces) > 0
      ])
    ])
    error_message = "A namespace-scoped policy association must list at least one namespace."
  }
}

# --- encryption and logging ------------------------------------------------

variable "create_kms_key" {
  description = "Create a KMS key for envelope encryption of Kubernetes secrets. Without encryption, Secret objects sit in etcd base64-encoded, which is encoding rather than encryption."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = "Existing KMS key for secret encryption, used when create_kms_key is false."
  type        = string
  default     = null
}

variable "kms_key_deletion_window" {
  description = "Days before a scheduled KMS key deletion takes effect."
  type        = number
  default     = 30
}

variable "node_volume_kms_key_arn" {
  description = "KMS key for node root volumes. Null uses the AWS-managed EBS key; encryption is on either way."
  type        = string
  default     = null
}

variable "enabled_cluster_log_types" {
  description = <<-EOT
    Control plane logs to ship to CloudWatch.

    `audit` is the one that matters: without it there is no record of who did what in the
    cluster, and an incident cannot be reconstructed. The others are cheap and occasionally
    decisive when debugging admission or authentication.
  EOT
  type        = list(string)
  default     = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
}

variable "log_retention_days" {
  description = "CloudWatch retention for control plane logs. The implicit EKS log group never expires, which is a slow silent bill."
  type        = number
  default     = 30
}

# --- IRSA ------------------------------------------------------------------

variable "create_oidc_provider" {
  description = "Create the IAM OIDC provider that makes IRSA possible. Almost always true."
  type        = bool
  default     = true
}

variable "attach_cni_policy_to_node_role" {
  description = <<-EOT
    Attach AmazonEKS_CNI_Policy to the node role.

    Off by default. On the node role it grants ENI manipulation to every pod on the node
    via IMDS. The correct home is an IRSA role for the aws-node service account, supplied
    through cluster_addons["vpc-cni"].service_account_role_arn.
  EOT
  type        = bool
  default     = false
}

# --- compute ---------------------------------------------------------------

variable "node_groups" {
  description = <<-EOT
    Managed node groups, keyed by name.

    Example:
      {
        system = {
          instance_types = ["t3.large"]
          min_size       = 2
          max_size       = 4
          desired_size   = 2
          taints = [{ key = "CriticalAddonsOnly", value = "true", effect = "NO_SCHEDULE" }]
        }
      }
  EOT

  type = map(object({
    instance_types             = optional(list(string), ["t3.large"])
    capacity_type              = optional(string, "ON_DEMAND")
    min_size                   = optional(number, 2)
    max_size                   = optional(number, 4)
    desired_size               = optional(number, 2)
    disk_size                  = optional(number, 50)
    max_unavailable_percentage = optional(number, 33)
    subnet_ids                 = optional(list(string))
    labels                     = optional(map(string), {})
    taints = optional(list(object({
      key    = string
      value  = optional(string)
      effect = string
    })), [])
  }))

  default = {}

  validation {
    condition = alltrue([
      for g in values(var.node_groups) : contains(["ON_DEMAND", "SPOT"], g.capacity_type)
    ])
    error_message = "capacity_type must be ON_DEMAND or SPOT."
  }

  validation {
    condition     = alltrue([for g in values(var.node_groups) : g.max_size >= g.min_size])
    error_message = "max_size must be greater than or equal to min_size."
  }

  validation {
    condition = alltrue([
      for g in values(var.node_groups) : alltrue([
        for t in g.taints : contains(["NO_SCHEDULE", "PREFER_NO_SCHEDULE", "NO_EXECUTE"], t.effect)
      ])
    ])
    error_message = "Taint effect must be NO_SCHEDULE, PREFER_NO_SCHEDULE or NO_EXECUTE."
  }
}

variable "cluster_addons" {
  description = <<-EOT
    EKS managed addons, keyed by addon name.

    Leave `version` null to take the default for the cluster's Kubernetes version. Pin it
    once the cluster matters, so an addon does not change underneath a running workload.

    Example:
      {
        vpc-cni = {
          service_account_role_arn = module.vpc_cni_irsa.role_arn
          configuration_values     = jsonencode({ env = { ENABLE_PREFIX_DELEGATION = "true" } })
        }
        coredns    = {}
        kube-proxy = {}
      }
  EOT

  type = map(object({
    version                  = optional(string)
    service_account_role_arn = optional(string)
    configuration_values     = optional(string)
  }))

  default = {}
}

variable "tags" {
  description = "Tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
