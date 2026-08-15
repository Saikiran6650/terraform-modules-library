terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 5.31 stabilised manage_master_user_password and the master_user_secret attribute.
      version = "~> 5.31"
    }
  }
}
