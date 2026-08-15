terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 5.29 introduced aws_vpc_security_group_{ingress,egress}_rule tagging support,
      # which this module relies on.
      version = "~> 5.29"
    }
  }
}
