locals {
  # Subnets are keyed by availability zone rather than by list index. Removing an AZ from the middle
  # of the list then destroys only that AZ's resources, instead of renumbering every index and forcing
  # a rebuild of unrelated subnets the way count would.
  public_subnets = {
    for idx, az in var.availability_zones : az => var.public_subnet_cidrs[idx]
    if length(var.public_subnet_cidrs) > 0
  }

  private_subnets = {
    for idx, az in var.availability_zones : az => var.private_subnet_cidrs[idx]
    if length(var.private_subnet_cidrs) > 0
  }

  data_subnets = {
    for idx, az in var.availability_zones : az => var.data_subnet_cidrs[idx]
    if length(var.data_subnet_cidrs) > 0
  }

  # NAT is only meaningful when there is a public tier to place it in and a private tier to serve.
  create_nat = var.enable_nat_gateway && length(local.public_subnets) > 0 && length(local.private_subnets) > 0

  nat_azs = local.create_nat ? (
    var.single_nat_gateway ? [var.availability_zones[0]] : var.availability_zones
  ) : []

  # With a single NAT gateway every private route table points at the one in the first AZ.
  nat_az_for = {
    for az in keys(local.private_subnets) : az => (
      var.single_nat_gateway ? var.availability_zones[0] : az
    )
  }

  common_tags = merge(var.tags, {
    Module = "terraform-modules-library/vpc"
  })
}

# ---------------------------------------------------------------------------
# VPC
# ---------------------------------------------------------------------------

resource "aws_vpc" "this" {
  cidr_block           = var.cidr_block
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.common_tags, {
    Name = var.name
  })

  # Cross-variable checks that a single variable validation block cannot express.
  lifecycle {
    precondition {
      condition     = length(var.public_subnet_cidrs) == 0 || length(var.public_subnet_cidrs) == length(var.availability_zones)
      error_message = "public_subnet_cidrs must be empty or contain exactly one CIDR per availability zone, in the same order."
    }

    precondition {
      condition     = length(var.private_subnet_cidrs) == 0 || length(var.private_subnet_cidrs) == length(var.availability_zones)
      error_message = "private_subnet_cidrs must be empty or contain exactly one CIDR per availability zone, in the same order."
    }

    precondition {
      condition     = length(var.data_subnet_cidrs) == 0 || length(var.data_subnet_cidrs) == length(var.availability_zones)
      error_message = "data_subnet_cidrs must be empty or contain exactly one CIDR per availability zone, in the same order."
    }

    precondition {
      condition     = !var.enable_nat_gateway || length(var.public_subnet_cidrs) > 0
      error_message = "enable_nat_gateway requires at least one public subnet, because NAT gateways must be placed in a subnet with a route to an internet gateway."
    }
  }
}

# The default security group allows all traffic between its members. Leaving it permissive means any
# resource launched without an explicit security group silently gets that behaviour, so it is emptied here.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.common_tags, {
    Name = "${var.name}-default-do-not-use"
  })
}

# ---------------------------------------------------------------------------
# Internet gateway and public tier
# ---------------------------------------------------------------------------

resource "aws_internet_gateway" "this" {
  count = length(local.public_subnets) > 0 ? 1 : 0

  vpc_id = aws_vpc.this.id

  tags = merge(local.common_tags, {
    Name = "${var.name}-igw"
  })
}

resource "aws_subnet" "public" {
  for_each = local.public_subnets

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = each.key

  # Public subnets host load balancers and NAT gateways, both of which need a public IP.
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, var.public_subnet_tags, {
    Name = "${var.name}-public-${each.key}"
    Tier = "public"
  })
}

resource "aws_route_table" "public" {
  count = length(local.public_subnets) > 0 ? 1 : 0

  vpc_id = aws_vpc.this.id

  tags = merge(local.common_tags, {
    Name = "${var.name}-public"
  })
}

resource "aws_route" "public_internet" {
  count = length(local.public_subnets) > 0 ? 1 : 0

  route_table_id         = aws_route_table.public[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this[0].id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public[0].id
}

# ---------------------------------------------------------------------------
# NAT gateways
# ---------------------------------------------------------------------------

resource "aws_eip" "nat" {
  for_each = toset(local.nat_azs)

  domain = "vpc"

  tags = merge(local.common_tags, {
    Name = "${var.name}-nat-${each.key}"
  })

  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  for_each = toset(local.nat_azs)

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id

  tags = merge(local.common_tags, {
    Name = "${var.name}-nat-${each.key}"
  })

  depends_on = [aws_internet_gateway.this]
}

# ---------------------------------------------------------------------------
# Private tier
# ---------------------------------------------------------------------------

resource "aws_subnet" "private" {
  for_each = local.private_subnets

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = each.key

  tags = merge(local.common_tags, var.private_subnet_tags, {
    Name = "${var.name}-private-${each.key}"
    Tier = "private"
  })
}

# One route table per AZ so that a per-AZ NAT gateway can be referenced without cross-AZ traffic.
resource "aws_route_table" "private" {
  for_each = local.private_subnets

  vpc_id = aws_vpc.this.id

  tags = merge(local.common_tags, {
    Name = "${var.name}-private-${each.key}"
  })
}

resource "aws_route" "private_nat" {
  for_each = local.create_nat ? local.private_subnets : {}

  route_table_id         = aws_route_table.private[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[local.nat_az_for[each.key]].id
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private[each.key].id
}

# ---------------------------------------------------------------------------
# Data tier — deliberately isolated, no route to NAT or the internet gateway
# ---------------------------------------------------------------------------

resource "aws_subnet" "data" {
  for_each = local.data_subnets

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = each.key

  tags = merge(local.common_tags, var.data_subnet_tags, {
    Name = "${var.name}-data-${each.key}"
    Tier = "data"
  })
}

resource "aws_route_table" "data" {
  for_each = local.data_subnets

  vpc_id = aws_vpc.this.id

  tags = merge(local.common_tags, {
    Name = "${var.name}-data-${each.key}"
  })
}

resource "aws_route_table_association" "data" {
  for_each = aws_subnet.data

  subnet_id      = each.value.id
  route_table_id = aws_route_table.data[each.key].id
}

# ---------------------------------------------------------------------------
# Gateway endpoints
#
# Gateway endpoints are free and are attached to route tables rather than to subnets. Associating them
# with the private and data tiers keeps S3 and DynamoDB traffic inside the AWS network and off the NAT
# gateway, which removes the per-GB data processing charge for the two highest-volume services.
# ---------------------------------------------------------------------------

data "aws_region" "current" {}

resource "aws_vpc_endpoint" "s3" {
  count = var.enable_s3_endpoint ? 1 : 0

  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.name}.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = concat(
    [for rt in aws_route_table.private : rt.id],
    [for rt in aws_route_table.data : rt.id],
  )

  tags = merge(local.common_tags, {
    Name = "${var.name}-s3"
  })
}

resource "aws_vpc_endpoint" "dynamodb" {
  count = var.enable_dynamodb_endpoint ? 1 : 0

  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.name}.dynamodb"
  vpc_endpoint_type = "Gateway"

  route_table_ids = concat(
    [for rt in aws_route_table.private : rt.id],
    [for rt in aws_route_table.data : rt.id],
  )

  tags = merge(local.common_tags, {
    Name = "${var.name}-dynamodb"
  })
}

# ---------------------------------------------------------------------------
# Flow logs
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name              = "/aws/vpc/${var.name}/flow-logs"
  retention_in_days = var.flow_logs_retention_days

  tags = merge(local.common_tags, {
    Name = "${var.name}-flow-logs"
  })
}

data "aws_iam_policy_document" "flow_logs_assume_role" {
  count = var.enable_flow_logs ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  # Scoped to this VPC's log group rather than "*", so the role cannot be used to write
  # into unrelated log groups if it is ever assumed by something else.
  statement {
    effect = "Allow"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]

    resources = [
      aws_cloudwatch_log_group.flow_logs[0].arn,
      "${aws_cloudwatch_log_group.flow_logs[0].arn}:*",
    ]
  }
}

resource "aws_iam_role" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name               = "${var.name}-vpc-flow-logs"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume_role[0].json

  tags = local.common_tags
}

resource "aws_iam_role_policy" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name   = "${var.name}-vpc-flow-logs"
  role   = aws_iam_role.flow_logs[0].id
  policy = data.aws_iam_policy_document.flow_logs[0].json
}

resource "aws_flow_log" "this" {
  count = var.enable_flow_logs ? 1 : 0

  vpc_id               = aws_vpc.this.id
  traffic_type         = "ALL"
  log_destination_type = "cloud-watch-logs"
  log_destination      = aws_cloudwatch_log_group.flow_logs[0].arn
  iam_role_arn         = aws_iam_role.flow_logs[0].arn

  tags = merge(local.common_tags, {
    Name = "${var.name}-flow-logs"
  })
}
