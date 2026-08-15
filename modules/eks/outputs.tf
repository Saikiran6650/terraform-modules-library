output "cluster_name" {
  description = "Name of the cluster."
  value       = aws_eks_cluster.this.name
}

output "cluster_arn" {
  description = "ARN of the cluster."
  value       = aws_eks_cluster.this.arn
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint."
  value       = aws_eks_cluster.this.endpoint
}

output "cluster_version" {
  description = "Kubernetes minor version currently running."
  value       = aws_eks_cluster.this.version
}

output "cluster_certificate_authority_data" {
  description = "Base64 CA certificate for the API server. Needed to build a kubeconfig."
  value       = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_security_group_id" {
  description = <<-EOT
    The security group EKS creates and attaches to both the control plane ENIs and the
    managed nodes. Reference this when allowing another security group to reach the cluster,
    rather than creating an overlapping group.
  EOT
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "oidc_provider_arn" {
  description = "ARN of the IAM OIDC provider. Pass to the iam-role module's oidc_provider_arn to create an IRSA role."
  value       = try(aws_iam_openid_connect_provider.this[0].arn, null)
}

output "oidc_provider_url" {
  description = "Full OIDC issuer URL, including the scheme."
  value       = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

output "oidc_provider_host" {
  description = <<-EOT
    OIDC issuer without the scheme, e.g. oidc.eks.us-east-1.amazonaws.com/id/ABC123.

    This is what the iam-role module needs as oidc_provider_host in order to build the
    condition keys `<host>:sub` and `<host>:aud`.
  EOT
  value       = local.oidc_issuer_host
}

output "cluster_iam_role_arn" {
  description = "ARN of the control plane role."
  value       = aws_iam_role.cluster.arn
}

output "node_iam_role_arn" {
  description = "ARN of the worker node role."
  value       = aws_iam_role.node.arn
}

output "node_iam_role_name" {
  description = "Name of the worker node role. Karpenter needs this to build its instance profile."
  value       = aws_iam_role.node.name
}

output "node_group_names" {
  description = "Names of the managed node groups."
  value       = [for g in aws_eks_node_group.this : g.node_group_name]
}

output "kms_key_arn" {
  description = "KMS key encrypting Kubernetes secrets, whether created here or supplied."
  value       = var.create_kms_key ? aws_kms_key.this[0].arn : var.kms_key_arn
}

output "cloudwatch_log_group_name" {
  description = "Log group receiving control plane logs, including the audit log."
  value       = aws_cloudwatch_log_group.cluster.name
}

output "kubeconfig_command" {
  description = "Command to configure kubectl against this cluster."
  value       = "aws eks update-kubeconfig --region ${data.aws_region.current.name} --name ${aws_eks_cluster.this.name}"
}

data "aws_region" "current" {}
