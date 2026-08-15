variable "name" {
  description = "Name of the security group. Also used as the prefix for rule resource names."
  type        = string
}

variable "description" {
  description = "What this security group is for. AWS requires a non-empty description and it cannot be changed after creation."
  type        = string

  validation {
    condition     = length(trimspace(var.description)) > 0
    error_message = "A description is required; a future reader needs to know why this group exists."
  }
}

variable "vpc_id" {
  description = "VPC the security group belongs to."
  type        = string
}

variable "ingress_rules" {
  description = <<-EOT
    Inbound rules. Each rule needs a unique `name`, which becomes its resource key.

    Exactly one source must be set per rule: `cidr_ipv4`, `cidr_ipv6`,
    `source_security_group_id`, or `prefix_list_id`.

    Referencing another security group rather than a CIDR is what makes tier isolation hold
    as instances come and go — the rule follows membership, not addresses.

    Example:
      [{
        name                     = "app-tier-http"
        description              = "HTTP from the application tier"
        from_port                = 8080
        to_port                  = 8080
        protocol                 = "tcp"
        source_security_group_id = module.app_sg.security_group_id
      }]
  EOT

  type = list(object({
    name                     = string
    description              = string
    from_port                = optional(number)
    to_port                  = optional(number)
    protocol                 = optional(string, "tcp")
    cidr_ipv4                = optional(string)
    cidr_ipv6                = optional(string)
    source_security_group_id = optional(string)
    prefix_list_id           = optional(string)
  }))

  default = []

  validation {
    condition = alltrue([
      for r in var.ingress_rules :
      length(compact([
        r.cidr_ipv4, r.cidr_ipv6, r.source_security_group_id, r.prefix_list_id
      ])) == 1
    ])
    error_message = "Each ingress rule must set exactly one of cidr_ipv4, cidr_ipv6, source_security_group_id or prefix_list_id."
  }

  validation {
    condition = alltrue([
      for r in var.ingress_rules :
      r.protocol == "-1" || (r.from_port != null && r.to_port != null)
    ])
    error_message = "Each ingress rule must set from_port and to_port unless protocol is \"-1\" (all traffic)."
  }

  validation {
    condition = alltrue([
      for r in var.ingress_rules :
      length(trimspace(r.description)) > 0
    ])
    error_message = "Each ingress rule needs a description. An undocumented rule is one nobody will ever feel safe deleting."
  }
}

variable "egress_rules" {
  description = <<-EOT
    Outbound rules. Same shape as ingress, with `destination_security_group_id` instead of
    `source_security_group_id`.

    Note that a security group with no egress rules allows no outbound traffic at all. That is
    a deliberate default here: this module does not silently add allow-all egress the way the
    AWS console does.
  EOT

  type = list(object({
    name                          = string
    description                   = string
    from_port                     = optional(number)
    to_port                       = optional(number)
    protocol                      = optional(string, "tcp")
    cidr_ipv4                     = optional(string)
    cidr_ipv6                     = optional(string)
    destination_security_group_id = optional(string)
    prefix_list_id                = optional(string)
  }))

  default = []

  validation {
    condition = alltrue([
      for r in var.egress_rules :
      length(compact([
        r.cidr_ipv4, r.cidr_ipv6, r.destination_security_group_id, r.prefix_list_id
      ])) == 1
    ])
    error_message = "Each egress rule must set exactly one of cidr_ipv4, cidr_ipv6, destination_security_group_id or prefix_list_id."
  }

  validation {
    condition = alltrue([
      for r in var.egress_rules :
      r.protocol == "-1" || (r.from_port != null && r.to_port != null)
    ])
    error_message = "Each egress rule must set from_port and to_port unless protocol is \"-1\" (all traffic)."
  }
}

variable "tags" {
  description = "Tags applied to the security group and every rule."
  type        = map(string)
  default     = {}
}
