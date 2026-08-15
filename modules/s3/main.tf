locals {
  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/s3"
  })
}

resource "aws_s3_bucket" "this" {
  bucket        = var.bucket_name
  force_destroy = var.force_destroy

  tags = merge(local.common_tags, {
    Name = var.bucket_name
  })

  lifecycle {
    precondition {
      condition     = !var.force_destroy || !var.is_production
      error_message = "force_destroy must not be enabled on a production bucket; it deletes every object without confirmation on `terraform destroy`."
    }
  }
}

# Every one of the four blocks below is a separate resource in provider v5, and every one of
# them is OFF by default in AWS. A bucket created without them is private-but-unversioned,
# unencrypted-at-rest-by-configuration, and one careless policy away from public.

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    # ACLs disabled. Object ownership by ACL is the mechanism behind most accidental public
    # S3 exposure; with BucketOwnerEnforced, ACLs are ignored entirely and access is
    # governed by policy alone.
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = var.versioning_enabled ? "Enabled" : "Suspended"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.kms_key_arn == null ? "AES256" : "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }

    # Reduces KMS request charges by caching a data key per object prefix. Only meaningful
    # with SSE-KMS, and there it can cut the KMS bill by orders of magnitude on a busy bucket.
    bucket_key_enabled = var.kms_key_arn != null
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count = length(var.lifecycle_rules) > 0 ? 1 : 0

  bucket = aws_s3_bucket.this.id

  dynamic "rule" {
    for_each = { for r in var.lifecycle_rules : r.id => r }

    content {
      id     = rule.value.id
      status = rule.value.enabled ? "Enabled" : "Disabled"

      filter {
        prefix = rule.value.prefix
      }

      dynamic "transition" {
        for_each = rule.value.transition_days == null ? [] : [1]

        content {
          days          = rule.value.transition_days
          storage_class = rule.value.transition_storage_class
        }
      }

      dynamic "expiration" {
        for_each = rule.value.expiration_days == null ? [] : [1]

        content {
          days = rule.value.expiration_days
        }
      }

      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_version_expiration_days == null ? [] : [1]

        content {
          noncurrent_days = rule.value.noncurrent_version_expiration_days
        }
      }

      # Incomplete multipart uploads are invisible in the console and billed as storage
      # forever. Cleaning them up is free money and is applied to every rule.
      abort_incomplete_multipart_upload {
        days_after_initiation = 7
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

# Access logging to a separate bucket. Self-logging is refused because it creates an
# infinite loop: each log write generates a log entry, which generates a log entry.
resource "aws_s3_bucket_logging" "this" {
  count = var.logging_target_bucket == null ? 0 : 1

  bucket        = aws_s3_bucket.this.id
  target_bucket = var.logging_target_bucket
  target_prefix = coalesce(var.logging_target_prefix, "${var.bucket_name}/")

  lifecycle {
    precondition {
      condition     = var.logging_target_bucket != var.bucket_name
      error_message = "A bucket must not log to itself; each log write generates another log entry."
    }
  }
}

data "aws_iam_policy_document" "this" {
  # Deny anything not using TLS. Without it a misconfigured client can transmit object
  # contents in plaintext, and the bucket's encryption settings say nothing about transit.
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.this.arn,
      "${aws_s3_bucket.this.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  # Deny uploads that ask for the wrong encryption, so an unencrypted PUT fails loudly
  # rather than silently landing as an exception to the bucket default.
  dynamic "statement" {
    for_each = var.deny_unencrypted_uploads ? [1] : []

    content {
      sid    = "DenyIncorrectEncryptionHeader"
      effect = "Deny"

      principals {
        type        = "*"
        identifiers = ["*"]
      }

      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this.arn}/*"]

      condition {
        test     = "StringNotEquals"
        variable = "s3:x-amz-server-side-encryption"
        values   = [var.kms_key_arn == null ? "AES256" : "aws:kms"]
      }

      # Requests that specify no encryption header at all inherit the bucket default, which
      # is already correct — so they must not be caught by this statement.
      condition {
        test     = "Null"
        variable = "s3:x-amz-server-side-encryption"
        values   = ["false"]
      }
    }
  }

  dynamic "statement" {
    for_each = var.additional_policy_statements

    content {
      sid       = statement.value.sid
      effect    = statement.value.effect
      actions   = statement.value.actions
      resources = statement.value.resources

      principals {
        type        = statement.value.principal_type
        identifiers = statement.value.principal_identifiers
      }
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id
  policy = data.aws_iam_policy_document.this.json

  # The public access block must exist first, or there is a window in which a policy could
  # be evaluated as granting public access.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
