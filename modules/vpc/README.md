# modules/vpc

A multi-availability-zone VPC with three subnet tiers, optional NAT, flow logs and gateway endpoints.

## What it builds

```
                          Internet
                              |
                      [ Internet Gateway ]
                              |
  ┌───────────────────────────┴───────────────────────────┐
  │  public tier        (one subnet per AZ, shared RT)     │  ALB, NAT gateways
  │  10.20.0.0/20  |  10.20.16.0/20  |  10.20.32.0/20      │
  └───────────────────────────┬───────────────────────────┘
                              │  NAT (per AZ by default)
  ┌───────────────────────────┴───────────────────────────┐
  │  private tier       (one subnet and RT per AZ)         │  application compute
  │  10.20.64.0/20 |  10.20.80.0/20  |  10.20.96.0/20      │  egress via NAT
  └───────────────────────────────────────────────────────┘

  ┌───────────────────────────────────────────────────────┐
  │  data tier          (one subnet and RT per AZ)         │  RDS, ElastiCache
  │  10.20.128.0/22 | 10.20.132.0/22 | 10.20.136.0/22      │  NO egress route
  └───────────────────────────────────────────────────────┘

  S3 and DynamoDB gateway endpoints attach to the private and data route tables.
  Flow logs (ALL traffic) go to CloudWatch Logs via a scoped IAM role.
```

## Why the data tier has no egress

The private tier reaches the internet through NAT because application code needs to pull dependencies, call
third-party APIs and reach AWS service endpoints. A database does not. Giving the data tier a default route
through NAT would mean that anything which lands on a database host — through a compromised application, a
malicious dependency, or an operator mistake — has a working outbound path to move data off the network.

Removing the route removes the path. The data tier can still be reached from the private tier via security
group rules, and can still reach S3 and DynamoDB through the gateway endpoints, which covers backup and
export use cases without a general egress route.

The cost is real: anything in the data tier that needs to call an AWS API not served by a gateway endpoint
requires an interface endpoint, which is billed per AZ per hour. That decision belongs to the caller, so this
module does not create interface endpoints.

## Usage

```hcl
module "vpc" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/vpc?ref=v0.1.0"

  name               = "platform-prod"
  cidr_block         = "10.20.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b", "us-east-1c"]

  public_subnet_cidrs  = ["10.20.0.0/20", "10.20.16.0/20", "10.20.32.0/20"]
  private_subnet_cidrs = ["10.20.64.0/20", "10.20.80.0/20", "10.20.96.0/20"]
  data_subnet_cidrs    = ["10.20.128.0/22", "10.20.132.0/22", "10.20.136.0/22"]

  tags = { Environment = "prod" }
}
```

A runnable version is in [`examples/vpc-multi-az`](../../examples/vpc-multi-az).

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `name` | `string` | — | Name prefix for the VPC and every child resource. 3–32 lowercase alphanumerics and hyphens. |
| `cidr_block` | `string` | — | VPC IPv4 CIDR, between `/16` and `/24`. |
| `availability_zones` | `list(string)` | — | Two or more AZs. Subnet CIDR lists must match this length and order. |
| `public_subnet_cidrs` | `list(string)` | `[]` | One CIDR per AZ. Empty skips the tier. |
| `private_subnet_cidrs` | `list(string)` | `[]` | One CIDR per AZ. Empty skips the tier. |
| `data_subnet_cidrs` | `list(string)` | `[]` | One CIDR per AZ. Empty skips the tier. |
| `enable_nat_gateway` | `bool` | `true` | Provision NAT so the private tier has egress. Requires a public tier. |
| `single_nat_gateway` | `bool` | `false` | Share one NAT gateway across all AZs. Cheaper, but egress then depends on one AZ. |
| `enable_flow_logs` | `bool` | `true` | Send ALL traffic flow logs to CloudWatch Logs. |
| `flow_logs_retention_days` | `number` | `14` | Retention period. Must be a value CloudWatch Logs accepts. |
| `enable_s3_endpoint` | `bool` | `true` | Gateway endpoint for S3. Free. |
| `enable_dynamodb_endpoint` | `bool` | `true` | Gateway endpoint for DynamoDB. Free. |
| `public_subnet_tags` | `map(string)` | `{}` | Extra tags on public subnets only. |
| `private_subnet_tags` | `map(string)` | `{}` | Extra tags on private subnets only. |
| `data_subnet_tags` | `map(string)` | `{}` | Extra tags on data subnets only. |
| `tags` | `map(string)` | `{}` | Tags applied to every resource. |

## Outputs

`vpc_id`, `vpc_arn`, `vpc_cidr_block`, `default_security_group_id`, `internet_gateway_id`,
`public_subnet_ids`, `private_subnet_ids`, `data_subnet_ids`,
`public_subnets_by_az`, `private_subnets_by_az`, `data_subnets_by_az`,
`public_route_table_id`, `private_route_table_ids`, `data_route_table_ids`,
`nat_gateway_ids`, `nat_public_ips`, `availability_zones`, `flow_logs_log_group_name`.

Subnet ID lists are ordered by availability zone. The `*_by_az` maps exist for callers that need to place a
resource in a specific zone rather than relying on list position.

## Notes on specific choices

**The default security group is emptied.** `aws_default_security_group` is declared with no rules, which
removes the allow-all-between-members behaviour AWS ships. Anything launched without an explicit security
group then gets no connectivity, which fails loudly instead of working insecurely.

**Preconditions instead of documentation.** The subnet CIDR lists must match the AZ list length. Rather than
writing that in a README and hoping, `aws_vpc` carries `lifecycle.precondition` blocks that fail at plan time
with a specific message.

**Flow log IAM is scoped to one log group.** The role's policy names this VPC's log group ARN rather than
`"*"`, so the role cannot write into unrelated log groups.

## Cost

The module's only meaningful recurring cost is NAT. At `us-east-1` list price a NAT gateway is roughly
$0.045/hour plus $0.045/GB processed — about $33/month per gateway before data. Three AZs therefore cost
roughly $100/month at idle. `single_nat_gateway = true` reduces that to about $33 at the cost of AZ-independent
egress. The S3 and DynamoDB gateway endpoints reduce the per-GB component and are free themselves.

Flow logs bill on CloudWatch Logs ingestion and storage; `ALL` traffic on a busy VPC is not free, which is why
the retention default is 14 days.

## Known limitations

- No IPv6 support.
- Network ACLs are left at the VPC default. Tier isolation here is enforced by routing and security groups.
- No interface endpoints; the right set is workload-specific.
- No Transit Gateway or peering. This module builds one VPC.
