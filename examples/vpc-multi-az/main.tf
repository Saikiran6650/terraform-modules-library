terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "terraform-modules-library"
      Example   = "vpc-multi-az"
      ManagedBy = "terraform"
    }
  }
}

# A three-AZ VPC with all three subnet tiers and one NAT gateway per zone.
# This is the shape a production workload should use.
module "vpc" {
  source = "../../modules/vpc"

  name               = var.name
  cidr_block         = "10.20.0.0/16"
  availability_zones = var.availability_zones

  # /20 per public and private subnet leaves room for 4091 usable addresses each.
  # /22 for the data tier is generous for databases but keeps the tiers on clean boundaries.
  public_subnet_cidrs  = ["10.20.0.0/20", "10.20.16.0/20", "10.20.32.0/20"]
  private_subnet_cidrs = ["10.20.64.0/20", "10.20.80.0/20", "10.20.96.0/20"]
  data_subnet_cidrs    = ["10.20.128.0/22", "10.20.132.0/22", "10.20.136.0/22"]

  enable_nat_gateway = true
  single_nat_gateway = false

  enable_flow_logs         = true
  flow_logs_retention_days = 14

  enable_s3_endpoint       = true
  enable_dynamodb_endpoint = true

  # Tags an EKS cluster would need in order to discover where to place load balancers.
  public_subnet_tags = {
    "kubernetes.io/role/elb" = "1"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"
  }

  tags = {
    Environment = "example"
  }
}
