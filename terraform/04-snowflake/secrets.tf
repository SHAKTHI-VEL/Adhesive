resource "aws_secretsmanager_secret" "snowflake" {
  name                    = "glue-oss-poc/snowflake"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "snowflake" {
  secret_id = aws_secretsmanager_secret.snowflake.id

  secret_string = jsonencode({
    account          = local.account
    url              = "${lower(local.account)}.snowflakecomputing.com"
    user             = snowflake_service_user.this.name
    role             = snowflake_account_role.loader.name
    transformer_role = snowflake_account_role.transformer.name
    warehouse        = snowflake_warehouse.this.name
    database         = snowflake_database.this.name
    private_key      = tls_private_key.service.private_key_pem_pkcs8
  })
}
