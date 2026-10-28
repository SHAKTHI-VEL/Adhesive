terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.69"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }

  backend "s3" {
    bucket       = "gop-tfstate-759945100734-ap-south-1"
    key          = "glue-oss-poc/01-infra.tfstate"
    region       = "ap-south-1"
    use_lockfile = true
    encrypt      = true
  }
}
