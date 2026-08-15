locals {
  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/asg"
  })
}

resource "aws_launch_template" "this" {
  name_prefix   = "${var.name}-"
  image_id      = var.ami_id
  instance_type = var.instance_type

  # No key_name. SSH keys on instances mean a long-lived credential that must be
  # distributed, rotated and revoked, and they leave no audit trail. Session Manager
  # provides shell access through IAM instead, which is auditable and revocable.
  # Set enable_ssm = true and the instance profile gets the required policy.

  iam_instance_profile {
    name = var.instance_profile_name
  }

  vpc_security_group_ids = var.security_group_ids

  # IMDSv2 required, not optional.
  #
  # IMDSv1 answers an unauthenticated GET, so any server-side request forgery in the
  # application can read the instance's IAM credentials. IMDSv2 requires a PUT to obtain a
  # token first, which SSRF generally cannot perform. The hop limit of 1 stops a container
  # on the host from reaching it at all.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = var.metadata_hop_limit
    instance_metadata_tags      = "enabled"
  }

  block_device_mappings {
    device_name = var.root_device_name

    ebs {
      volume_size           = var.root_volume_size
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
      throughput            = var.root_volume_throughput
      iops                  = var.root_volume_iops
    }
  }

  monitoring {
    # One-minute CloudWatch metrics instead of five. Costs a few cents per instance and is
    # the difference between seeing a spike and seeing a smooth line where a spike was.
    enabled = var.detailed_monitoring
  }

  dynamic "instance_market_options" {
    for_each = var.use_spot ? [1] : []

    content {
      market_type = "spot"

      spot_options {
        spot_instance_type             = "one-time"
        instance_interruption_behavior = "terminate"
      }
    }
  }

  user_data = var.user_data == null ? null : base64encode(var.user_data)

  # Tags must be applied per resource type; an instance does not inherit launch template
  # tags automatically, and an untagged instance is invisible to cost allocation.
  tag_specifications {
    resource_type = "instance"
    tags = merge(local.common_tags, {
      Name = var.name
    })
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge(local.common_tags, {
      Name = "${var.name}-root"
    })
  }

  tag_specifications {
    resource_type = "network-interface"
    tags          = local.common_tags
  }

  tags = local.common_tags

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = !var.use_spot || !var.is_production
      error_message = "Spot instances are refused for production in this module. Interruption is a two-minute warning, which is fine for batch work and not fine for a request-serving tier without explicit handling."
    }
  }
}

resource "aws_autoscaling_group" "this" {
  name_prefix = "${var.name}-"

  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity

  vpc_zone_identifier = var.subnet_ids
  target_group_arns   = var.target_group_arns

  # ELB health checks, not just EC2. EC2 health only notices a failed instance; ELB health
  # notices an instance that is running but no longer serving, which is the more common
  # failure and the one that silently degrades capacity.
  health_check_type         = length(var.target_group_arns) > 0 ? "ELB" : "EC2"
  health_check_grace_period = var.health_check_grace_period

  # Spread across availability zones before packing any one of them.
  availability_zone_distribution {
    capacity_distribution_strategy = "balanced-best-effort"
  }

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  # Replace instances automatically when the launch template changes — this is what makes
  # an AMI or user-data update actually roll out, rather than applying only to instances
  # launched later by a scaling event.
  instance_refresh {
    strategy = "Rolling"

    preferences {
      # Keep enough capacity serving that the refresh itself is not an outage.
      min_healthy_percentage = var.refresh_min_healthy_percentage
      instance_warmup        = var.health_check_grace_period
      # Stop a broken rollout rather than replacing every instance with a broken one.
      auto_rollback = true
    }

    triggers = ["launch_template", "desired_capacity"]
  }

  # Wait for instances to pass ELB health checks before the apply is considered complete.
  # Without this, `terraform apply` returns success while the tier is still unhealthy.
  wait_for_capacity_timeout = var.wait_for_capacity_timeout
  min_elb_capacity          = length(var.target_group_arns) > 0 ? var.min_size : null

  # Terminate the oldest launch configuration first so a refresh converges rather than
  # cycling arbitrary instances.
  termination_policies = ["OldestLaunchTemplate", "OldestInstance"]

  # Protect instances that are mid-request from a scale-in event.
  default_instance_warmup = var.health_check_grace_period

  dynamic "tag" {
    for_each = merge(local.common_tags, { Name = var.name })

    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
    # desired_capacity drifts by design once a scaling policy is active; treating that
    # drift as a change would make every plan want to reset the tier's size.
    ignore_changes = [desired_capacity]

    precondition {
      condition     = var.max_size >= var.min_size
      error_message = "max_size must be greater than or equal to min_size."
    }

    precondition {
      condition     = !var.is_production || var.min_size >= 2
      error_message = "A production tier needs at least two instances; one instance means every deployment and every instance failure is an outage."
    }

    precondition {
      condition     = !var.is_production || length(var.subnet_ids) >= 2
      error_message = "A production autoscaling group must span at least two availability zones."
    }
  }
}

# Target tracking rather than step scaling. It needs one number — the CPU level to hold —
# instead of a set of thresholds, cooldowns and adjustments that interact in ways nobody
# can predict from reading them.
resource "aws_autoscaling_policy" "cpu_target_tracking" {
  count = var.enable_cpu_scaling ? 1 : 0

  name                   = "${var.name}-cpu-target-tracking"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value = var.cpu_target_value

    # Scaling in is the dangerous direction: too eager and capacity is removed just as a
    # traffic spike arrives. AWS defaults to disabled=false; this makes the choice explicit.
    disable_scale_in = var.disable_scale_in
  }
}

# Request-rate scaling. More directly correlated with load than CPU for an I/O-bound
# service, where CPU can stay flat while latency climbs.
resource "aws_autoscaling_policy" "request_count_tracking" {
  count = var.enable_request_scaling && var.alb_target_group_label != null ? 1 : 0

  name                   = "${var.name}-request-target-tracking"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = var.alb_target_group_label
    }

    target_value     = var.requests_per_target_target_value
    disable_scale_in = var.disable_scale_in
  }
}
