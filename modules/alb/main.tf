locals {
  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/alb"
  })
}

resource "aws_lb" "this" {
  name               = var.name
  internal           = var.internal
  load_balancer_type = "application"
  security_groups    = var.security_group_ids
  subnets            = var.subnet_ids

  # Deletion protection on production load balancers. The ALB is the DNS target; deleting
  # one is an immediate outage that a `terraform destroy` in the wrong directory can cause.
  enable_deletion_protection = var.enable_deletion_protection

  # Reject requests with malformed headers rather than passing them to the target. Defends
  # against request smuggling, where a front end and a back end disagree about where one
  # request ends and the next begins.
  drop_invalid_header_fields = true

  # Long enough to cover a slow upstream, short enough that a stuck connection does not
  # occupy a slot indefinitely.
  idle_timeout = var.idle_timeout

  enable_cross_zone_load_balancing = true
  enable_http2                     = true

  dynamic "access_logs" {
    for_each = var.access_logs_bucket == null ? [] : [1]

    content {
      bucket  = var.access_logs_bucket
      prefix  = var.access_logs_prefix
      enabled = true
    }
  }

  tags = merge(local.common_tags, {
    Name = var.name
  })

  lifecycle {
    precondition {
      condition     = length(var.subnet_ids) >= 2
      error_message = "An ALB requires subnets in at least two availability zones."
    }

    precondition {
      condition     = var.certificate_arn != null || !var.enable_https
      error_message = "enable_https requires certificate_arn. Terminating TLS without a certificate is not possible."
    }
  }
}

resource "aws_lb_target_group" "this" {
  name        = var.name
  port        = var.target_port
  protocol    = var.target_protocol
  vpc_id      = var.vpc_id
  target_type = var.target_type

  # Give in-flight requests time to finish before a draining target is removed. Set this
  # shorter than the application's own shutdown drain, or the ALB stops sending traffic
  # before the app has stopped accepting it — which is the wrong way round.
  deregistration_delay = var.deregistration_delay

  health_check {
    enabled = true
    path    = var.health_check_path
    port    = "traffic-port"
    # Explicit protocol: inheriting it silently breaks the moment target_protocol changes.
    protocol            = var.target_protocol
    matcher             = var.health_check_matcher
    interval            = var.health_check_interval
    timeout             = var.health_check_timeout
    healthy_threshold   = var.health_check_healthy_threshold
    unhealthy_threshold = var.health_check_unhealthy_threshold
  }

  dynamic "stickiness" {
    for_each = var.stickiness_enabled ? [1] : []

    content {
      type            = "lb_cookie"
      cookie_duration = var.stickiness_duration
      enabled         = true
    }
  }

  tags = merge(local.common_tags, {
    Name = var.name
  })

  # The target group name is referenced by the listener, so a replacement must exist before
  # the original is destroyed.
  lifecycle {
    create_before_destroy = true

    precondition {
      # The ALB health check should point at readiness, not liveness. Readiness is the
      # signal that means "route traffic here"; liveness only means "do not kill me".
      condition     = var.health_check_path != "/healthz"
      error_message = "Point the ALB health check at a readiness endpoint such as /readyz, not at a liveness endpoint. Liveness stays healthy while a pod is deliberately draining, so an ALB checking it will keep sending traffic to a target that is shutting down."
    }
  }
}

# HTTPS listener. This is where TLS terminates.
resource "aws_lb_listener" "https" {
  count = var.enable_https ? 1 : 0

  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = var.certificate_arn

  # An explicit modern policy. The AWS default lags behind and still permits TLS 1.0/1.1
  # on some load balancers created from older templates.
  ssl_policy = var.ssl_policy

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  tags = local.common_tags
}

# Port 80 exists only to redirect. It never forwards to a target, so there is no path by
# which a request reaches the application unencrypted.
resource "aws_lb_listener" "http_redirect" {
  count = var.enable_https ? 1 : 0

  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  tags = local.common_tags
}

# Plain HTTP listener, for environments with no certificate — internal load balancers
# behind a mesh, or a dev environment without a domain. Guarded so it cannot coexist
# with HTTPS.
resource "aws_lb_listener" "http" {
  count = var.enable_https ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  tags = local.common_tags

  lifecycle {
    precondition {
      condition     = !var.is_internet_facing_production
      error_message = "A plain HTTP listener is refused on an internet-facing production load balancer. Provide certificate_arn and set enable_https."
    }
  }
}
