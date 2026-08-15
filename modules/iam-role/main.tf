locals {
  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/iam-role"
  })

  has_service_trust = length(var.trusted_services) > 0
  has_arn_trust     = length(var.trusted_role_arns) > 0
  has_oidc_trust    = var.oidc_provider_arn != null
}

data "aws_iam_policy_document" "assume_role" {
  # Service principals: EC2, Lambda, ECS tasks, and so on.
  dynamic "statement" {
    for_each = local.has_service_trust ? [1] : []

    content {
      sid     = "TrustServices"
      effect  = "Allow"
      actions = ["sts:AssumeRole"]

      principals {
        type        = "Service"
        identifiers = var.trusted_services
      }

      # Confused-deputy protection. Without this, a service in another AWS account can ask
      # the same AWS service to assume this role on its behalf. Scoping to this account
      # closes that, and it costs nothing.
      dynamic "condition" {
        for_each = var.restrict_service_trust_to_account ? [1] : []

        content {
          test     = "StringEquals"
          variable = "aws:SourceAccount"
          values   = [data.aws_caller_identity.current.account_id]
        }
      }
    }
  }

  # Specific IAM principals in this or another account.
  dynamic "statement" {
    for_each = local.has_arn_trust ? [1] : []

    content {
      sid     = "TrustPrincipals"
      effect  = "Allow"
      actions = ["sts:AssumeRole"]

      principals {
        type        = "AWS"
        identifiers = var.trusted_role_arns
      }

      # An external ID is the standard defence when a third party assumes a role in your
      # account: knowing the ARN alone is then not enough.
      dynamic "condition" {
        for_each = var.external_id != null ? [1] : []

        content {
          test     = "StringEquals"
          variable = "sts:ExternalId"
          values   = [var.external_id]
        }
      }

      dynamic "condition" {
        for_each = var.require_mfa ? [1] : []

        content {
          test     = "Bool"
          variable = "aws:MultiFactorAuthPresent"
          values   = ["true"]
        }
      }
    }
  }

  # Web identity federation. Covers EKS IRSA and CI providers such as GitHub Actions.
  dynamic "statement" {
    for_each = local.has_oidc_trust ? [1] : []

    content {
      sid     = "TrustWebIdentity"
      effect  = "Allow"
      actions = ["sts:AssumeRoleWithWebIdentity"]

      principals {
        type        = "Federated"
        identifiers = [var.oidc_provider_arn]
      }

      # StringEquals, never StringLike, on the subject. A wildcard subject is the single
      # most common IRSA misconfiguration: it lets every service account in the cluster
      # assume the role, not just the intended one.
      dynamic "condition" {
        for_each = length(var.oidc_subjects) > 0 ? [1] : []

        content {
          test     = "StringEquals"
          variable = "${var.oidc_provider_host}:sub"
          values   = var.oidc_subjects
        }
      }

      dynamic "condition" {
        for_each = length(var.oidc_audiences) > 0 ? [1] : []

        content {
          test     = "StringEquals"
          variable = "${var.oidc_provider_host}:aud"
          values   = var.oidc_audiences
        }
      }
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_iam_role" "this" {
  name        = var.name
  description = var.description
  path        = var.path

  assume_role_policy = data.aws_iam_policy_document.assume_role.json

  # A permissions boundary caps what this role can ever be granted, even by a future
  # policy attachment. It is the difference between "this role is scoped" and "this role
  # is scoped and cannot be widened by accident".
  permissions_boundary = var.permissions_boundary_arn

  max_session_duration  = var.max_session_duration
  force_detach_policies = true

  tags = merge(local.common_tags, {
    Name = var.name
  })

  lifecycle {
    precondition {
      condition     = local.has_service_trust || local.has_arn_trust || local.has_oidc_trust
      error_message = "The role needs at least one trust: trusted_services, trusted_role_arns, or oidc_provider_arn. A role nothing can assume is dead configuration."
    }

    precondition {
      condition     = !local.has_oidc_trust || length(var.oidc_subjects) > 0
      error_message = "oidc_provider_arn requires oidc_subjects. An OIDC trust without a subject condition can be assumed by every identity that provider issues."
    }
  }
}

# Inline policies. Used for permissions that exist only to serve this role — they are
# deleted with it, so they cannot be left behind as orphans.
resource "aws_iam_role_policy" "inline" {
  for_each = var.inline_policies

  name   = each.key
  role   = aws_iam_role.this.id
  policy = each.value
}

# Managed policy attachments. Used for permissions shared across several roles.
resource "aws_iam_role_policy_attachment" "managed" {
  for_each = toset(var.managed_policy_arns)

  role       = aws_iam_role.this.name
  policy_arn = each.value
}

# An instance profile is the wrapper EC2 requires in order to attach a role to an instance.
# Nothing else uses it, so it is created only on request.
resource "aws_iam_instance_profile" "this" {
  count = var.create_instance_profile ? 1 : 0

  name = var.name
  path = var.path
  role = aws_iam_role.this.name

  tags = local.common_tags

  lifecycle {
    create_before_destroy = true
  }
}
