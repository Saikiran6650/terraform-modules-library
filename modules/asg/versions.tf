terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 5.68 added availability_zone_distribution on aws_autoscaling_group.
      version = "~> 5.68"
    }
  }
}
