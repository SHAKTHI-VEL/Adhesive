locals {
  generated_passwords = toset([
    "mysql_root",
    "mysql_app",
    "mysql_debezium",
    "postgres_app",
    "postgres_debezium",
    "platform_airflow",
    "platform_hive_metastore",
    "platform_openmetadata",
    "airflow_admin",
    "airflow_webserver_secret",
    "grafana_admin",
  ])
}

# Alphanumeric only: these end up in JDBC URLs and shell commands.
resource "random_password" "generated" {
  for_each = local.generated_passwords

  length  = 24
  special = false
}

# Fernet keys are 32 url-safe base64 bytes, padded to 44 characters.
resource "random_id" "airflow_fernet" {
  byte_length = 32
}

resource "aws_secretsmanager_secret" "app" {
  for_each = toset(["mysql", "postgres", "platform-db", "airflow", "grafana"])

  name                    = "glue-oss-poc/${each.key}"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "mysql" {
  secret_id = aws_secretsmanager_secret.app["mysql"].id
  secret_string = jsonencode({
    root_password     = random_password.generated["mysql_root"].result
    app_user          = "app"
    app_password      = random_password.generated["mysql_app"].result
    debezium_user     = "debezium"
    debezium_password = random_password.generated["mysql_debezium"].result
  })
}

resource "aws_secretsmanager_secret_version" "postgres" {
  secret_id = aws_secretsmanager_secret.app["postgres"].id
  secret_string = jsonencode({
    app_user          = "app"
    app_password      = random_password.generated["postgres_app"].result
    debezium_user     = "debezium"
    debezium_password = random_password.generated["postgres_debezium"].result
  })
}

resource "aws_secretsmanager_secret_version" "platform_db" {
  secret_id = aws_secretsmanager_secret.app["platform-db"].id
  secret_string = jsonencode({
    airflow_user            = "airflow"
    airflow_password        = random_password.generated["platform_airflow"].result
    hive_metastore_user     = "hive_metastore"
    hive_metastore_password = random_password.generated["platform_hive_metastore"].result
    openmetadata_user       = "openmetadata"
    openmetadata_password   = random_password.generated["platform_openmetadata"].result
  })
}

resource "aws_secretsmanager_secret_version" "airflow" {
  secret_id = aws_secretsmanager_secret.app["airflow"].id
  secret_string = jsonencode({
    admin_user       = "admin"
    admin_password   = random_password.generated["airflow_admin"].result
    fernet_key       = "${random_id.airflow_fernet.b64_url}="
    webserver_secret = random_password.generated["airflow_webserver_secret"].result
  })
}

resource "aws_secretsmanager_secret_version" "grafana" {
  secret_id = aws_secretsmanager_secret.app["grafana"].id
  secret_string = jsonencode({
    admin_user     = "admin"
    admin_password = random_password.generated["grafana_admin"].result
  })
}
