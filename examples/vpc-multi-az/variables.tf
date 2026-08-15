variable "region" {
  description = "AWS region to deploy the example into."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Name prefix for the example VPC."
  type        = string
  default     = "example-platform"
}

variable "availability_zones" {
  description = "Availability zones for the example. Must match the region and the number of subnet CIDRs in main.tf."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b", "us-east-1c"]
}
