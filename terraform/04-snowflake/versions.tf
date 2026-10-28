terraform {
  required_version = ">= 1.10"

  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.22"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.69"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }
  }

  backend "s3" {
    bucket       = "gop-tfstate-759945100734-ap-south-1"
    key          = "glue-oss-poc/04-snowflake.tfstate"
    region       = "ap-south-1"
    use_lockfile = true
    encrypt      = true
  }
}
