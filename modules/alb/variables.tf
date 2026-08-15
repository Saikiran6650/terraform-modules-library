variable "name" {
  description = "Name of the load balancer and its target group."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9-]{0,30}$", var.name))
    error_message = "ALB names are limited to 32 characters of alphanumerics and hyphens, and must not start with a hyphen."
  }
}

variable "vpc_id" {
  description = "VPC containing the targets."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets to place the load balancer in. Two or more availability zones. Public subnets for an internet-facing ALB, private for an internal one."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups for the load balancer."
  type        = list(string)
}

variable "internal" {
  description = "Internal load balancer, reachable only from inside the VPC."
  type        = bool
  default     = false
}

variable "is_internet_facing_production" {
  description = "Set true for an internet-facing production ALB. Blocks the plain HTTP listener path."
  type        = bool
  default     = false
}

# --- TLS -------------------------------------------------------------------

variable "enable_https" {
  description = "Create an HTTPS listener on 443 and redirect 80 to it. Requires certificate_arn."
  type        = bool
  default     = true
}

variable "certificate_arn" {
  description = "ACM certificate ARN for the HTTPS listener. Must be in the same region as the load balancer."
  type        = string
  default     = null
}

variable "ssl_policy" {
  description = "TLS negotiation policy. The default requires TLS 1.2 or better; the AWS default still permits older versions on some load balancers."
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

# --- targets ---------------------------------------------------------------

variable "target_port" {
  description = "Port the targets listen on."
  type        = number
  default     = 8080
}

variable "target_protocol" {
  description = "Protocol between the load balancer and the targets. HTTP is normal when the VPC is trusted; HTTPS adds re-encryption in transit."
  type        = string
  default     = "HTTP"

  validation {
    condition     = contains(["HTTP", "HTTPS"], var.target_protocol)
    error_message = "target_protocol must be HTTP or HTTPS."
  }
}

variable "target_type" {
  description = "instance for EC2 and autoscaling groups, ip for Fargate or pod IPs."
  type        = string
  default     = "instance"

  validation {
    condition     = contains(["instance", "ip", "lambda", "alb"], var.target_type)
    error_message = "target_type must be one of instance, ip, lambda or alb."
  }
}

variable "deregistration_delay" {
  description = <<-EOT
    Seconds the load balancer keeps sending in-flight requests to a draining target.

    Set this SHORTER than the application's own shutdown drain. If the app stops accepting
    connections before the ALB stops sending them, the result is exactly the 502s the drain
    was meant to prevent.
  EOT
  type        = number
  default     = 30
}

# --- health check ----------------------------------------------------------

variable "health_check_path" {
  description = "Health check path. Point this at a READINESS endpoint, not a liveness one — the module refuses /healthz."
  type        = string
  default     = "/readyz"
}

variable "health_check_matcher" {
  description = "HTTP status codes considered healthy."
  type        = string
  default     = "200"
}

variable "health_check_interval" {
  description = "Seconds between health checks."
  type        = number
  default     = 15
}

variable "health_check_timeout" {
  description = "Seconds to wait for a health check response. Must be less than the interval."
  type        = number
  default     = 5

  validation {
    condition     = var.health_check_timeout >= 2 && var.health_check_timeout <= 120
    error_message = "health_check_timeout must be between 2 and 120 seconds."
  }
}

variable "health_check_healthy_threshold" {
  description = "Consecutive successes before a target is considered healthy."
  type        = number
  default     = 2
}

variable "health_check_unhealthy_threshold" {
  description = "Consecutive failures before a target is removed. Low values react fast; too low and a single slow response evicts a healthy target."
  type        = number
  default     = 3
}

# --- behaviour -------------------------------------------------------------

variable "idle_timeout" {
  description = "Seconds an idle connection is held open."
  type        = number
  default     = 60
}

variable "stickiness_enabled" {
  description = "Pin a client to one target with a cookie. Avoid unless the application holds session state — it undermines even load distribution and makes a rolling update visible to users."
  type        = bool
  default     = false
}

variable "stickiness_duration" {
  description = "Stickiness cookie lifetime in seconds."
  type        = number
  default     = 86400
}

variable "enable_deletion_protection" {
  description = "Block deletion of the load balancer. Leave on in production."
  type        = bool
  default     = false
}

variable "access_logs_bucket" {
  description = "S3 bucket for access logs. The bucket policy must allow the ELB service account to write. Null disables logging."
  type        = string
  default     = null
}

variable "access_logs_prefix" {
  description = "Key prefix for access logs."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
