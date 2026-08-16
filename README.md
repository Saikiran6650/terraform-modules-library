# terraform-modules-library

Reusable, versioned Terraform modules for AWS infrastructure. These are the building blocks consumed by
[`terraform-aws-network-foundation`](https://github.com/Saikiran6650/terraform-aws-network-foundation),
[`terraform-aws-three-tier-app`](https://github.com/Saikiran6650/terraform-aws-three-tier-app) and
[`terraform-aws-eks-platform`](https://github.com/Saikiran6650/terraform-aws-eks-platform).

## Problem

Infrastructure written directly as root modules gets copy-pasted between environments and projects. Each copy
drifts: one has flow logs, another doesn't; one encrypts its volumes, another forgot. Security review has to
happen per-copy, and a fix applied in one place silently fails to reach the others.

The alternative is to treat infrastructure like software — a small set of modules with explicit inputs, validated
contracts, documented outputs and a version number, consumed by reference rather than by duplication. A security
fix then lands in one module and propagates by version bump.

## Objective

Provide a minimal set of modules that are:

- **Opinionated about safety, unopinionated about topology.** Encryption, logging and least-privilege are defaults
  you must deliberately disable; CIDR layout and instance sizing are yours to choose.
- **Composable.** Modules expose IDs and ARNs so callers can wire them together, and never reach into each other.
- **Validated.** Inputs are type-constrained and range-checked at plan time, not discovered at apply time.
- **Testable.** Every module has a runnable example, and the example is what CI plans against.

## Modules

| Module | Status | Purpose |
|---|---|---|
| [`modules/vpc`](modules/vpc) | Available | Multi-AZ VPC with public / private / isolated data tiers, optional NAT, flow logs and gateway endpoints |
| `modules/security-group` | Available | Rule-driven security groups with tier-to-tier references instead of CIDR sprawl |
| `modules/iam-role` | Available | Assumable roles with scoped inline policies and optional IRSA trust |
| `modules/alb` | Available | HTTPS-only ALB with ACM, HTTP→HTTPS redirect and access logging |
| `modules/asg` | Available | Launch template and autoscaling group with SSM-only access (no SSH key) and target-tracking scaling |
| `modules/rds` | Available | Encrypted Multi-AZ RDS in an isolated subnet group with managed master password |
| `modules/s3` | Available | Private bucket with versioning, SSE, public access block and lifecycle rules |
| `modules/eks` | Implemented, not yet in this repo's CI | EKS control plane with KMS-encrypted secrets, full control-plane log export, and IRSA / access-entry trust |

`modules/eks` is consumed by `terraform-aws-eks-platform` (pinned to `v0.3.0`), but `.github/workflows/ci.yml`'s
`validate` job does not currently include `modules/eks` in its `working_directories` list — it isn't `fmt`/`validate`/
`tflint`/Checkov-checked by this repository's own CI the way the other seven modules are. That gap is worth closing
before the next tag.

## Repository structure

```
modules/            One directory per module. No module depends on another.
examples/           Runnable root modules. CI plans against these.
.github/workflows/  fmt, validate, tflint, checkov, and plan-on-PR
```

## Usage

Reference a module by Git tag so consumers pin an explicit version:

```hcl
module "vpc" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/vpc?ref=v0.1.0"

  name               = "platform-prod"
  cidr_block         = "10.20.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b", "us-east-1c"]

  public_subnet_cidrs  = ["10.20.0.0/20",  "10.20.16.0/20",  "10.20.32.0/20"]
  private_subnet_cidrs = ["10.20.64.0/20", "10.20.80.0/20",  "10.20.96.0/20"]
  data_subnet_cidrs    = ["10.20.128.0/22","10.20.132.0/22", "10.20.136.0/22"]

  enable_nat_gateway = true
  single_nat_gateway = false  # false = one NAT per AZ; see the cost note below

  tags = {
    Environment = "prod"
    ManagedBy   = "terraform"
  }
}
```

## Prerequisites

- Terraform >= 1.6.0
- AWS provider ~> 5.0
- AWS credentials with permission to manage VPC, EC2, IAM and CloudWatch Logs resources

Authentication is expected to come from the environment — an assumed role, SSO profile, or GitHub Actions OIDC.
No module accepts credentials as an input, and none should.

## Design decisions

**Three subnet tiers, not two.** Public and private is the common split, but it leaves databases in the same
tier as application servers. The `data` tier here is genuinely isolated: it has no route to a NAT gateway and
therefore no outbound internet path at all. A compromised application host cannot use the database tier to
exfiltrate outward.

**`for_each` over `count`.** Subnets are keyed by availability zone, so removing an AZ from the middle of the
list destroys only that AZ's resources. With `count`, the same edit renumbers every index and forces a rebuild
of unrelated subnets.

**NAT gateways are per-AZ by default.** A single shared NAT is roughly a third of the cost but makes one AZ a
dependency for every private subnet's egress — an AZ failure then takes out egress cluster-wide. `single_nat_gateway`
exists for non-production and is documented as the cost/availability trade-off it is, rather than being silently
defaulted either way.

**Gateway endpoints for S3 and DynamoDB are on by default.** They are free, they remove NAT data-processing
charges for the two highest-volume AWS services, and they keep that traffic off the public internet. There is no
good reason to opt out, so opting out requires saying so.

**Flow logs default to on.** Without them, a network incident is unreconstructable after the fact. The retention
default is deliberately short (14 days) so the default configuration is cheap; extend it where compliance requires.

## Trade-offs and limitations

- IPv6 is not implemented. Adding it means dual-stack subnets, egress-only gateways and route changes throughout —
  worth doing, but it belongs in its own change rather than bolted on.
- Network ACLs are left at the VPC default (allow-all). Security groups are stateful and sufficient for the tier
  isolation this module implements; NACLs add a stateless second layer that is easy to get subtly wrong. They
  belong in a caller that has a specific reason for them.
- Transit Gateway and VPC peering are out of scope. This module builds one VPC well; inter-VPC connectivity is a
  topology decision that belongs to the caller.
- The module creates no interface endpoints. They cost money per-AZ per-endpoint and the right set depends
  entirely on the workload, so that choice stays with the caller.

## Testing

```bash
terraform fmt -recursive -check
terraform -chdir=examples/vpc-multi-az init -backend=false
terraform -chdir=examples/vpc-multi-az validate
tflint --recursive
checkov -d . --framework terraform
```

CI runs all of the above on every pull request. Terratest coverage for apply/destroy cycles is planned but not
yet present — the examples are validated, not applied, so nothing in CI costs money.

## Future improvements

- Terratest suite that applies `examples/vpc-multi-az` in a sandbox account and asserts routing behaviour
- Add `modules/eks` to the CI `validate` job's `working_directories` so all eight modules are checked, not seven
- Publish to the Terraform Registry so consumers can use `source = "Saikiran6650/vpc/aws"` with version constraints

## License

MIT — see [LICENSE](LICENSE).
