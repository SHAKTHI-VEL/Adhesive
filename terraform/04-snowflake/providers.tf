# Admin credentials come from the environment, never from files in this repo:
# SNOWFLAKE_ORGANIZATION_NAME, SNOWFLAKE_ACCOUNT_NAME, SNOWFLAKE_USER, SNOWFLAKE_ROLE,
# SNOWFLAKE_AUTHENTICATOR=SNOWFLAKE_JWT and SNOWFLAKE_PRIVATE_KEY. See README.md.
provider "snowflake" {}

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
