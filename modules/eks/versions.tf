terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 5.60 stabilised aws_eks_access_entry and aws_eks_access_policy_association,
      # which this module uses instead of the aws-auth ConfigMap.
      version = "~> 5.60"
    }

    # Used only to read the OIDC issuer's certificate thumbprint for the IAM provider.
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}
