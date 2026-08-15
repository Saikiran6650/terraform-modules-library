variable "name" {
  description = "Name prefix applied to the VPC and all child resources. Also used as the Name tag on the VPC."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$", var.name))
    error_message = "The name must be 3-32 lowercase alphanumeric characters or hyphens, and may not start or end with a hyphen."
  }
}

variable "cidr_block" {
  description = "IPv4 CIDR block for the VPC. Must be between /16 and /24."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.cidr_block))
    error_message = "The cidr_block must be a valid IPv4 CIDR block, for example 10.0.0.0/16."
  }

  validation {
    condition     = tonumber(split("/", var.cidr_block)[1]) >= 16 && tonumber(split("/", var.cidr_block)[1]) <= 24
    error_message = "AWS only accepts VPC CIDR blocks between /16 and /28; this module additionally requires /24 or larger to leave room for three subnet tiers."
  }
}

variable "availability_zones" {
  description = <<-EOT
    Availability zones to spread subnets across, for example ["us-east-1a", "us-east-1b"].
    Two or more is required for any highly available workload. Each subnet CIDR list must
    have exactly one entry per availability zone, in the same order.
  EOT
  type        = list(string)

  validation {
    condition     = length(var.availability_zones) >= 2
    error_message = "At least two availability zones are required. A single-AZ VPC cannot host a highly available workload, and ALBs require subnets in two or more zones."
  }

  validation {
    condition     = length(var.availability_zones) == length(distinct(var.availability_zones))
    error_message = "The availability_zones list must not contain duplicates."
  }
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for the public tier, one per availability zone. Load balancers and NAT gateways live here. Pass an empty list to skip the tier."
  type        = list(string)
  default     = []
}

variable "private_subnet_cidrs" {
  description = "CIDR blocks for the private tier, one per availability zone. Application compute lives here and reaches the internet through NAT."
  type        = list(string)
  default     = []
}

variable "data_subnet_cidrs" {
  description = <<-EOT
    CIDR blocks for the isolated data tier, one per availability zone. Databases and caches live here.
    This tier has no route to a NAT gateway and therefore no outbound internet path at all, which is
    deliberate: a compromised application host cannot use the data tier to exfiltrate outward.
  EOT
  type        = list(string)
  default     = []
}

variable "enable_nat_gateway" {
  description = "Provision NAT gateways so the private tier has outbound internet access. Disable only if the private tier genuinely needs no egress."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = <<-EOT
    Route all private subnets through one NAT gateway in the first availability zone instead of one per zone.
    Roughly a third of the cost, but the private tier's egress then depends on a single AZ remaining healthy.
    Reasonable for dev and test; not for production.
  EOT
  type        = bool
  default     = false
}

variable "enable_flow_logs" {
  description = "Send VPC flow logs to CloudWatch Logs. Without these, a network incident cannot be reconstructed after the fact."
  type        = bool
  default     = true
}

variable "flow_logs_retention_days" {
  description = "CloudWatch Logs retention for flow logs, in days. The default is deliberately short to keep the default configuration cheap."
  type        = number
  default     = 14

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.flow_logs_retention_days)
    error_message = "The flow_logs_retention_days value must be one of the retention periods CloudWatch Logs accepts (1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653)."
  }
}

variable "enable_s3_endpoint" {
  description = "Create a gateway VPC endpoint for S3. Free, removes NAT data-processing charges for S3 traffic, and keeps that traffic off the public internet."
  type        = bool
  default     = true
}

variable "enable_dynamodb_endpoint" {
  description = "Create a gateway VPC endpoint for DynamoDB. Same rationale as the S3 endpoint."
  type        = bool
  default     = true
}

variable "public_subnet_tags" {
  description = "Extra tags applied only to public subnets. Commonly used for Kubernetes discovery, for example { \"kubernetes.io/role/elb\" = \"1\" }."
  type        = map(string)
  default     = {}
}

variable "private_subnet_tags" {
  description = "Extra tags applied only to private subnets, for example { \"kubernetes.io/role/internal-elb\" = \"1\" }."
  type        = map(string)
  default     = {}
}

variable "data_subnet_tags" {
  description = "Extra tags applied only to data subnets."
  type        = map(string)
  default     = {}
}

variable "tags" {
  description = "Tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}
