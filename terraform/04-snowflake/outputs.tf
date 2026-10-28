output "account_identifier" {
  value = local.account
}

output "secret_name" {
  value = aws_secretsmanager_secret.snowflake.name
}
