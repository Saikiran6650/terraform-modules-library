locals {
  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/eks"
  })

  # The OIDC issuer URL without its scheme. Needed to build the condition keys in every
  # IRSA trust policy, which look like:
  #   oidc.eks.us-east-1.amazonaws.com/id/ABC123:sub
  oidc_issuer_host = replace(aws_eks_cluster.this.identity[0].oidc[0].issuer, "https://", "")
}

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------------------
# KMS key for envelope encryption of Kubernetes secrets
#
# Without this, Secret objects are stored in etcd base64-encoded, which is encoding, not
# encryption. Anyone with etcd access — or an etcd backup — reads them in plaintext.
# ---------------------------------------------------------------------------

resource "aws_kms_key" "this" {
  count = var.create_kms_key ? 1 : 0

  description             = "Envelope encryption for ${var.cluster_name} Kubernetes secrets"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_key_deletion_window

  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-eks-secrets"
  })
}

resource "aws_kms_alias" "this" {
  count = var.create_kms_key ? 1 : 0

  name          = "alias/${var.cluster_name}-eks-secrets"
  target_key_id = aws_kms_key.this[0].key_id
}

# ---------------------------------------------------------------------------
# Cluster IAM role
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "cluster_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name               = "${var.cluster_name}-cluster"
  description        = "EKS control plane role for ${var.cluster_name}"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume_role.json

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "cluster" {
  for_each = toset([
    "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSClusterPolicy",
    # Grants the control plane permission to manage the ENIs and security groups that
    # back Services of type LoadBalancer created before the AWS LB Controller exists.
    "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSVPCResourceController",
  ])

  role       = aws_iam_role.cluster.name
  policy_arn = each.value
}

# ---------------------------------------------------------------------------
# Control plane
# ---------------------------------------------------------------------------

resource "aws_eks_cluster" "this" {
  name     = var.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  vpc_config {
    subnet_ids = var.subnet_ids

    # Private endpoint always on: nodes and in-cluster workloads then reach the API server
    # over the VPC rather than out through NAT and back in over the internet.
    endpoint_private_access = true

    # Public endpoint is a deliberate choice, not a default. With it off, kubectl and CI
    # must reach the API through a VPN, Direct Connect or a bastion — more secure, and a
    # real operational cost that should be chosen rather than inherited.
    endpoint_public_access  = var.endpoint_public_access
    public_access_cidrs     = var.public_access_cidrs
    security_group_ids      = var.additional_security_group_ids
  }

  access_config {
    # API rather than the aws-auth ConfigMap. The ConfigMap approach has no audit trail,
    # no IAM integration, and a single malformed edit locks every operator out of the
    # cluster with no recovery path short of recreating it.
    authentication_mode = var.authentication_mode

    # The identity running `terraform apply` gets cluster-admin. Off by default because in
    # CI that identity is a pipeline role, and silently granting it admin is not a decision
    # to make implicitly.
    bootstrap_cluster_creator_admin_permissions = var.bootstrap_cluster_creator_admin_permissions
  }

  dynamic "encryption_config" {
    for_each = var.create_kms_key || var.kms_key_arn != null ? [1] : []

    content {
      provider {
        key_arn = var.create_kms_key ? aws_kms_key.this[0].arn : var.kms_key_arn
      }
      resources = ["secrets"]
    }
  }

  # Audit is the one that matters. Without it there is no record of who did what in the
  # cluster, which makes an incident unreconstructable. The others are cheap and useful.
  enabled_cluster_log_types = var.enabled_cluster_log_types

  tags = merge(local.common_tags, {
    Name = var.cluster_name
  })

  depends_on = [
    aws_iam_role_policy_attachment.cluster,
    aws_cloudwatch_log_group.cluster,
  ]

  lifecycle {
    precondition {
      condition     = length(var.subnet_ids) >= 2
      error_message = "EKS requires subnets in at least two availability zones."
    }

    precondition {
      condition     = !var.endpoint_public_access || length(var.public_access_cidrs) > 0
      error_message = "A public API endpoint requires public_access_cidrs. Leaving it as 0.0.0.0/0 exposes the Kubernetes API to the internet; name the ranges that need it."
    }

    precondition {
      condition     = !var.is_production || !contains(var.public_access_cidrs, "0.0.0.0/0")
      error_message = "A production cluster must not expose its API endpoint to 0.0.0.0/0."
    }
  }
}

# Created explicitly rather than letting EKS create it implicitly, so retention is
# controlled. The implicit log group defaults to never expiring, which is a slow, silent
# CloudWatch bill.
resource "aws_cloudwatch_log_group" "cluster" {
  name              = "/aws/eks/${var.cluster_name}/cluster"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.create_kms_key ? aws_kms_key.this[0].arn : null

  tags = local.common_tags
}

# ---------------------------------------------------------------------------
# IRSA — IAM Roles for Service Accounts
#
# This is the mechanism that lets a pod assume an AWS role without any static credential.
# The cluster issues a projected service account token; AWS trusts this OIDC provider and
# exchanges that token for temporary credentials.
#
# The alternative — attaching permissions to the node role — grants them to every pod on
# the node, which makes least privilege impossible at the workload level.
# ---------------------------------------------------------------------------

data "tls_certificate" "oidc" {
  url = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "this" {
  count = var.create_oidc_provider ? 1 : 0

  url             = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.oidc.certificates[0].sha1_fingerprint]

  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-oidc"
  })
}

# ---------------------------------------------------------------------------
# Node group IAM role
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "node_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "${var.cluster_name}-node"
  description        = "EKS worker node role for ${var.cluster_name}"
  assume_role_policy = data.aws_iam_policy_document.node_assume_role.json

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset(concat([
    "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
    # Session Manager instead of SSH. No inbound rule, no key material, sessions in CloudTrail.
    "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore",
    ],
    # AmazonEKS_CNI_Policy is deliberately NOT attached to the node role by default.
    # It grants ENI manipulation to every pod on the node via IMDS. The correct home is an
    # IRSA role for the aws-node service account, which is what the vpc-cni addon uses.
    var.attach_cni_policy_to_node_role ? ["arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKS_CNI_Policy"] : [],
  ))

  role       = aws_iam_role.node.name
  policy_arn = each.value
}

# ---------------------------------------------------------------------------
# Managed node groups
# ---------------------------------------------------------------------------

resource "aws_launch_template" "node" {
  for_each = var.node_groups

  name_prefix = "${var.cluster_name}-${each.key}-"

  vpc_security_group_ids = concat(
    [aws_eks_cluster.this.vpc_config[0].cluster_security_group_id],
    var.node_security_group_ids,
  )

  # IMDSv2 required. IMDSv1 answers an unauthenticated GET, so any SSRF in a pod that can
  # reach 169.254.169.254 reads the node role's credentials.
  #
  # Hop limit 2, not 1: a pod is one network hop further from IMDS than a process on the
  # host, so 1 breaks the CNI and any workload that legitimately uses the node role.
  # Blocking pod access to IMDS entirely is better still, and belongs in a NetworkPolicy
  # or the CNI's own configuration rather than here.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
    instance_metadata_tags      = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = each.value.disk_size
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.node_volume_kms_key_arn
      delete_on_termination = true
    }
  }

  monitoring {
    enabled = true
  }

  tag_specifications {
    resource_type = "instance"
    tags = merge(local.common_tags, {
      Name = "${var.cluster_name}-${each.key}"
    })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = local.common_tags
  }

  tags = local.common_tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_eks_node_group" "this" {
  for_each = var.node_groups

  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.cluster_name}-${each.key}"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = coalesce(each.value.subnet_ids, var.node_subnet_ids)

  scaling_config {
    min_size     = each.value.min_size
    max_size     = each.value.max_size
    desired_size = each.value.desired_size
  }

  # How many nodes may be unavailable during a version upgrade. A percentage rather than a
  # count so the setting stays sensible as the group grows.
  update_config {
    max_unavailable_percentage = each.value.max_unavailable_percentage
  }

  instance_types = each.value.instance_types
  capacity_type  = each.value.capacity_type

  launch_template {
    id      = aws_launch_template.node[each.key].id
    version = aws_launch_template.node[each.key].latest_version
  }

  labels = each.value.labels

  dynamic "taint" {
    for_each = each.value.taints

    content {
      key    = taint.value.key
      value  = taint.value.value
      effect = taint.value.effect
    }
  }

  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-${each.key}"
  })

  lifecycle {
    # desired_size drifts by design once an autoscaler is running. Treating that as a
    # change would make every plan want to reset the cluster's size.
    ignore_changes = [scaling_config[0].desired_size]

    precondition {
      condition     = !var.is_production || each.value.capacity_type != "SPOT" || each.value.min_size >= 3
      error_message = "A production spot node group needs at least three nodes so a single interruption does not remove a third of capacity."
    }
  }

  depends_on = [aws_iam_role_policy_attachment.node]
}

# ---------------------------------------------------------------------------
# Cluster access entries
#
# Replaces the aws-auth ConfigMap. Each entry maps an IAM principal to Kubernetes groups
# or to an EKS access policy, as a real AWS resource with an audit trail.
# ---------------------------------------------------------------------------

resource "aws_eks_access_entry" "this" {
  for_each = var.access_entries

  cluster_name      = aws_eks_cluster.this.name
  principal_arn     = each.value.principal_arn
  kubernetes_groups = each.value.kubernetes_groups
  type              = "STANDARD"

  tags = local.common_tags
}

resource "aws_eks_access_policy_association" "this" {
  for_each = {
    for pair in flatten([
      for entry_key, entry in var.access_entries : [
        for policy in entry.policy_associations : {
          key           = "${entry_key}-${basename(policy.policy_arn)}-${policy.access_scope_type}"
          principal_arn = entry.principal_arn
          policy_arn    = policy.policy_arn
          scope_type    = policy.access_scope_type
          namespaces    = policy.namespaces
        }
      ]
    ]) : pair.key => pair
  }

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value.principal_arn
  policy_arn    = each.value.policy_arn

  access_scope {
    type = each.value.scope_type
    # Namespace-scoped access is how a team gets admin over its own namespace without
    # getting it over the whole cluster.
    namespaces = each.value.scope_type == "namespace" ? each.value.namespaces : null
  }

  depends_on = [aws_eks_access_entry.this]
}

# ---------------------------------------------------------------------------
# Cluster addons
#
# Managed addons rather than Helm charts for the components EKS itself owns: they are
# version-pinned, upgraded through the EKS API, and get an IRSA role rather than borrowing
# the node role's permissions.
#
# On ordering: EKS installs default versions of vpc-cni, kube-proxy and coredns when the
# cluster is created, so nodes can join before Terraform manages these resources. What
# `aws_eks_addon` does here is *adopt* those installations and pin their versions.
#
# The `depends_on` below is for coredns specifically. coredns runs as a Deployment, so it
# cannot reach ACTIVE until there is at least one node to schedule it on — creating the
# addon before the node group exists leaves the apply waiting on a pod that can never be
# placed. The networking addons do not care about the ordering either way.
# ---------------------------------------------------------------------------

resource "aws_eks_addon" "this" {
  for_each = var.cluster_addons

  cluster_name  = aws_eks_cluster.this.name
  addon_name    = each.key
  addon_version = each.value.version

  # OVERWRITE rather than NONE: an addon whose configuration has drifted should be
  # reconciled back to what Terraform declares, not left in an unknown state.
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  service_account_role_arn = each.value.service_account_role_arn
  configuration_values     = each.value.configuration_values

  # Leave the addon's Kubernetes resources in place if the addon is removed from Terraform,
  # rather than deleting CNI or DNS out from under a running cluster.
  preserve = true

  tags = local.common_tags

  depends_on = [aws_eks_node_group.this]
}
