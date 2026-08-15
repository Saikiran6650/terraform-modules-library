locals {
  # Rules are keyed by a caller-supplied name rather than by list index.
  #
  # This matters more than it looks. With `count` over a list, deleting the second of five
  # rules renumbers rules 3-5, and Terraform destroys and recreates all of them. On a
  # security group that means a window where the rule is genuinely absent. Keying by name
  # makes a deletion affect exactly one rule.
  ingress = { for rule in var.ingress_rules : rule.name => rule }
  egress  = { for rule in var.egress_rules : rule.name => rule }

  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/security-group"
  })
}

resource "aws_security_group" "this" {
  name        = var.name
  description = var.description
  vpc_id      = var.vpc_id

  tags = merge(local.common_tags, {
    Name = var.name
  })

  # A security group cannot be replaced while a network interface still references it, so
  # Terraform must create the replacement before destroying the original.
  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = length(var.ingress_rules) == length(distinct([for r in var.ingress_rules : r.name]))
      error_message = "Every ingress rule needs a unique name; names are used as resource keys."
    }

    precondition {
      condition     = length(var.egress_rules) == length(distinct([for r in var.egress_rules : r.name]))
      error_message = "Every egress rule needs a unique name; names are used as resource keys."
    }
  }
}

# Discrete rule resources rather than inline `ingress {}` blocks.
#
# Inline blocks make the security group the sole owner of its ruleset: any rule added out of
# band is reverted on the next apply, and every rule change rewrites the whole group. Discrete
# resources let a single rule be added, changed or removed as its own plan entry, which is
# both safer and far easier to read in a diff.
resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each = local.ingress

  security_group_id = aws_security_group.this.id
  description       = each.value.description

  ip_protocol = each.value.protocol
  from_port   = each.value.protocol == "-1" ? null : each.value.from_port
  to_port     = each.value.protocol == "-1" ? null : each.value.to_port

  # Exactly one source type per rule, enforced by variable validation.
  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  referenced_security_group_id = each.value.source_security_group_id
  prefix_list_id               = each.value.prefix_list_id

  tags = merge(local.common_tags, {
    Name = "${var.name}-ingress-${each.key}"
  })
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each = local.egress

  security_group_id = aws_security_group.this.id
  description       = each.value.description

  ip_protocol = each.value.protocol
  from_port   = each.value.protocol == "-1" ? null : each.value.from_port
  to_port     = each.value.protocol == "-1" ? null : each.value.to_port

  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  referenced_security_group_id = each.value.destination_security_group_id
  prefix_list_id               = each.value.prefix_list_id

  tags = merge(local.common_tags, {
    Name = "${var.name}-egress-${each.key}"
  })
}
