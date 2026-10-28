module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.7.3"

  name = "gop-vpc"
  cidr = var.vpc_cidr
  azs  = local.azs

  # /19 private subnets: pods take VPC IPs, so they need room.
  private_subnets = [cidrsubnet(var.vpc_cidr, 3, 0), cidrsubnet(var.vpc_cidr, 3, 1)]
  public_subnets  = [cidrsubnet(var.vpc_cidr, 8, 128), cidrsubnet(var.vpc_cidr, 8, 129)]

  enable_nat_gateway     = true
  single_nat_gateway     = true
  one_nat_gateway_per_az = false

  public_subnet_tags = {
    "kubernetes.io/role/elb" = "1"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"
    "karpenter.sh/discovery"          = var.cluster_name
  }
}
