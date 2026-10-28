---
name: terraform-aws-eks
description: Use when writing or changing any Terraform under terraform/ for the Glue OSS POC — VPC, EKS, Karpenter IAM, the Terraform-owned ALB, S3, ECR, Pod Identity, Secrets Manager, budgets. Covers stage layout, module choices, tagging and cost guardrails.
---

# Terraform conventions for the Glue OSS POC (AWS / EKS)

## Stage layout (never collapse into one root module)
| Stage | State | Contents |
|---|---|---|
| `00-bootstrap` | local | S3 state bucket, AWS Budget + alerts |
| `01-infra` | S3 | VPC, EKS, system node group, Karpenter infra, ALB + TGs + rules, ECR, S3 buckets, Pod Identity, Secrets Manager |
| `02-platform` | S3 | Helm releases for controllers/operators + observability |
| `03-data` | S3 | Sources, data platform apps, TargetGroupBindings |
| `04-snowflake` | S3 | Snowflake objects |

- Later stages read earlier ones with `data "terraform_remote_state"`.
- Kubernetes and Helm providers in 02/03 authenticate with an `exec` block (`aws eks get-token --cluster-name ...`).
- Never use a static token, and never configure the k8s providers in 01.

## Backend
```hcl
terraform {
  backend "s3" {
    bucket       = "<state-bucket>"
    key          = "glue-oss-poc/01-infra.tfstate"
    region       = "ap-south-1"
    use_lockfile = true   # native S3 locking, no DynamoDB
    encrypt      = true
  }
}
```

## Versions
- Require a recent Terraform 1.x. Keep the code OpenTofu-compatible in case the user prefers it.
- Pin providers with `~>` on the minor version: `aws`, `helm`, `kubernetes`, `tls`, `random`, `snowflakedb/snowflake`.
- Modules:
  - `terraform-aws-modules/vpc/aws`
  - `terraform-aws-modules/eks/aws`
  - `terraform-aws-modules/eks/aws//modules/karpenter`
- **Read each module's current README and UPGRADE guide before use.** Recent EKS module majors renamed inputs (for example `cluster_name` → `name`, `cluster_version` → `kubernetes_version`). Use whatever the pinned version expects.
- Record every pinned version in `versions.md`.

## Tagging and naming
- `provider "aws" { default_tags { tags = local.tags } }`, where `local.tags = { project = "glue-oss-poc", owner = var.owner, ttl = "demo" }`.
- Prefix every resource name with `gop-`.

## Cost guardrails (mandatory)
- Single NAT gateway: `single_nat_gateway = true`, `one_nat_gateway_per_az = false`.
- System node group: 2× `t3.large` on-demand. Everything else runs on Karpenter.
- Destroy-friendly settings:
  - S3 `force_destroy = true`
  - ECR `force_delete = true`
  - Secrets Manager `recovery_window_in_days = 0`
  - No EKS deletion protection
  - CloudWatch log groups with 1-day retention, or control-plane logging disabled
- Never create: RDS, OpenSearch Service, MSK, extra ALBs/NLBs, EFS, VPC endpoints (unless asked), or anything Multi-AZ.
- No `LoadBalancer` Services and no `Ingress` objects. Services are `ClusterIP`; exposure is only via TargetGroupBinding to the Terraform ALB.

## EKS specifics
- Authentication mode `API`, with `enable_cluster_creator_admin_permissions = true`.
- EKS-managed addons: `vpc-cni`, `coredns` (tolerating the `CriticalAddonsOnly` taint), `kube-proxy`, `eks-pod-identity-agent`, `aws-ebs-csi-driver` (Pod Identity role), `metrics-server`.
- Use **EKS Pod Identity** (`aws_eks_pod_identity_association`) for all workload IAM. Use IRSA only if a chart forces it.
- Karpenter submodule: enable Pod Identity, the SQS interruption queue, and a node IAM role including `AmazonSSMManagedInstanceCore`.
- Tag the private subnets and node security group with `karpenter.sh/discovery = <cluster>`.

## The ALB (Terraform-owned)
- `aws_lb`: application, internet-facing, in the public subnets. Its SG allows port 80 (and 443 with ACM) from `var.allowed_cidrs` only.
- `aws_lb_target_group`: `target_type = "ip"`, cluster VPC, health checks per plan.md section 5, `deregistration_delay = 10`, and the `matcher` set to `200-399` where apps redirect.
- `aws_lb_listener_rule`: `path_pattern { values = ["/grafana", "/grafana/*"] }` with explicit priorities. The listener's default action forwards to OpenMetadata.
- Outputs: `alb_dns_name` and `target_group_arns = { grafana = ..., ... }` for stages 02/03.
- In Terraform, allow ALB SG → the EKS cluster/node security group on each app's container port. Leave `networking` out of TargetGroupBindings so the controller doesn't manage SG rules, and document this choice.

## Workflow
1. Run `terraform fmt -recursive`, then `terraform validate`, then `terraform plan -out tfplan`.
2. Summarise the plan for the user: resource counts and anything that costs money per hour.
3. Wait for an explicit "yes" before `terraform apply tfplan`.
4. Never run `destroy` outside `scripts/teardown.sh` without asking.
