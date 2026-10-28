data "terraform_remote_state" "infra" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "glue-oss-poc/01-infra.tfstate"
    region = var.region
  }
}

locals {
  infra        = data.terraform_remote_state.infra.outputs
  cluster_name = local.infra.cluster_name

  # Short-lived token from the AWS CLI, never a static credential.
  exec_args = ["eks", "get-token", "--cluster-name", local.cluster_name, "--region", var.region]
  ca_cert   = base64decode(local.infra.cluster_certificate_authority_data)
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project = "glue-oss-poc"
      owner   = var.owner
      ttl     = "demo"
    }
  }
}

provider "kubernetes" {
  host                   = local.infra.cluster_endpoint
  cluster_ca_certificate = local.ca_cert

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = local.exec_args
  }
}

provider "helm" {
  kubernetes = {
    host                   = local.infra.cluster_endpoint
    cluster_ca_certificate = local.ca_cert

    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = local.exec_args
    }
  }
}

provider "kubectl" {
  host                   = local.infra.cluster_endpoint
  cluster_ca_certificate = local.ca_cert
  load_config_file       = false

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = local.exec_args
  }
}

data "terraform_remote_state" "platform" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "glue-oss-poc/02-platform.tfstate"
    region = var.region
  }
}
