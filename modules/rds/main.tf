locals {
  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/rds"
  })

  # Enhanced monitoring needs a service role. Created here rather than asked of the caller,
  # because a monitoring interval with no role is a confusing apply-time failure.
  create_monitoring_role = var.monitoring_interval > 0 && var.monitoring_role_arn == null
}

resource "aws_db_subnet_group" "this" {
  name       = var.name
  subnet_ids = var.subnet_ids

  description = "Subnet group for ${var.name}"

  tags = merge(local.common_tags, {
    Name = var.name
  })

  lifecycle {
    precondition {
      condition     = length(var.subnet_ids) >= 2
      error_message = "RDS requires subnets in at least two availability zones, even for a single-AZ instance."
    }
  }
}

# A parameter group of its own, even when empty.
#
# Using `default.mysql8.0` means every parameter change requires creating a group and
# restarting anyway, at the worst possible moment. Owning one from the start makes the
# first parameter change a routine modification rather than a migration.
resource "aws_db_parameter_group" "this" {
  name_prefix = "${var.name}-"
  family      = var.parameter_group_family
  description = "Parameter group for ${var.name}"

  dynamic "parameter" {
    for_each = var.parameters

    content {
      name         = parameter.value.name
      value        = parameter.value.value
      apply_method = parameter.value.apply_method
    }
  }

  tags = local.common_tags

  lifecycle {
    create_before_destroy = true
  }
}

data "aws_iam_policy_document" "monitoring_assume_role" {
  count = local.create_monitoring_role ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "monitoring" {
  count = local.create_monitoring_role ? 1 : 0

  name_prefix        = "${var.name}-rds-monitoring-"
  assume_role_policy = data.aws_iam_policy_document.monitoring_assume_role[0].json

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  count = local.create_monitoring_role ? 1 : 0

  role       = aws_iam_role.monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "this" {
  identifier = var.name

  engine         = var.engine
  engine_version = var.engine_version
  instance_class = var.instance_class

  # --- storage ------------------------------------------------------------
  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage # enables storage autoscaling
  storage_type          = var.storage_type

  # Not optional in this module. An unencrypted RDS instance cannot be encrypted later
  # without a snapshot-restore migration, so the only safe default is on from the start.
  storage_encrypted = true
  kms_key_id        = var.kms_key_arn

  # --- credentials --------------------------------------------------------
  db_name  = var.database_name
  username = var.master_username

  # RDS generates the master password, stores it in Secrets Manager and rotates it.
  #
  # The alternative — a Terraform variable — puts the password in state in plaintext,
  # in the shell history of whoever set it, and usually in a tfvars file that eventually
  # gets committed. This removes the secret from Terraform's blast radius entirely.
  manage_master_user_password   = var.manage_master_user_password
  master_user_secret_kms_key_id = var.master_password_kms_key_arn
  password                      = var.manage_master_user_password ? null : var.master_password

  # IAM database authentication: connect with a short-lived token from an IAM role instead
  # of a password. The correct end state for application access.
  iam_database_authentication_enabled = var.iam_database_authentication_enabled

  # --- networking ---------------------------------------------------------
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.security_group_ids
  parameter_group_name   = aws_db_parameter_group.this.name
  port                   = var.port

  # The data tier has no route to the internet. This is the second, independent control.
  publicly_accessible = false

  # --- availability -------------------------------------------------------
  multi_az = var.multi_az

  # --- backup and recovery ------------------------------------------------
  backup_retention_period = var.backup_retention_period
  backup_window           = var.backup_window
  maintenance_window      = var.maintenance_window
  copy_tags_to_snapshot   = true
  delete_automated_backups = var.delete_automated_backups

  # A final snapshot on delete. skip_final_snapshot = true is how a mistaken destroy
  # becomes unrecoverable data loss rather than a bad afternoon.
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.name}-final-${formatdate("YYYYMMDDhhmmss", timestamp())}"

  deletion_protection = var.deletion_protection

  # --- observability ------------------------------------------------------
  # Without log exports, the only way to read the error log is the console, one page at a
  # time, and it is gone after the instance is replaced.
  enabled_cloudwatch_logs_exports = var.enabled_cloudwatch_logs_exports

  performance_insights_enabled          = var.performance_insights_enabled
  performance_insights_retention_period = var.performance_insights_enabled ? var.performance_insights_retention_period : null
  performance_insights_kms_key_id       = var.performance_insights_enabled ? var.kms_key_arn : null

  monitoring_interval = var.monitoring_interval
  monitoring_role_arn = local.create_monitoring_role ? aws_iam_role.monitoring[0].arn : var.monitoring_role_arn

  # --- maintenance --------------------------------------------------------
  auto_minor_version_upgrade = var.auto_minor_version_upgrade
  apply_immediately          = var.apply_immediately

  tags = merge(local.common_tags, {
    Name = var.name
  })

  lifecycle {
    # The generated final snapshot identifier embeds a timestamp, which would otherwise
    # show as a diff on every plan.
    ignore_changes = [final_snapshot_identifier]

    precondition {
      condition     = !var.is_production || var.multi_az
      error_message = "Production requires multi_az. A single-AZ instance means an AZ failure is a full outage with a restore-from-backup recovery time."
    }

    precondition {
      condition     = !var.is_production || var.backup_retention_period >= 7
      error_message = "Production requires at least 7 days of backup retention."
    }

    precondition {
      condition     = !var.is_production || var.deletion_protection
      error_message = "Production requires deletion_protection."
    }

    precondition {
      condition     = !var.is_production || !var.skip_final_snapshot
      error_message = "Production must not skip the final snapshot; that setting turns an accidental destroy into permanent data loss."
    }

    precondition {
      condition     = var.manage_master_user_password || var.master_password != null
      error_message = "Either enable manage_master_user_password or supply master_password. Prefer the former: a Terraform-supplied password is stored in state in plaintext."
    }

    precondition {
      condition     = var.max_allocated_storage == null || var.max_allocated_storage > var.allocated_storage
      error_message = "max_allocated_storage must exceed allocated_storage for storage autoscaling to be meaningful."
    }
  }
}

# Alarms on the two failure modes that actually page someone: running out of disk, and
# running out of connections. Both give warning; neither is noticed without an alarm.
resource "aws_cloudwatch_metric_alarm" "free_storage" {
  count = var.create_alarms ? 1 : 0

  alarm_name          = "${var.name}-free-storage-low"
  alarm_description   = "Free storage on ${var.name} is below the threshold. Storage autoscaling may not keep up with a runaway write."
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  comparison_operator = "LessThanThreshold"
  threshold           = var.free_storage_alarm_threshold_bytes
  treat_missing_data  = "breaching"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.this.identifier
  }

  alarm_actions = var.alarm_sns_topic_arns
  ok_actions    = var.alarm_sns_topic_arns

  tags = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "cpu" {
  count = var.create_alarms ? 1 : 0

  alarm_name          = "${var.name}-cpu-high"
  alarm_description   = "Sustained high CPU on ${var.name}."
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  treat_missing_data  = "notBreaching"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.this.identifier
  }

  alarm_actions = var.alarm_sns_topic_arns
  ok_actions    = var.alarm_sns_topic_arns

  tags = local.common_tags
}
