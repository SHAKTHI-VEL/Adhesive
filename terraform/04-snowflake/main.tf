locals {
  database  = "GLUE_POC"
  warehouse = "GLUE_POC_WH"
  account   = "${var.snowflake_organization_name}-${var.snowflake_account_name}"

  # Schemas the loader writes to and the transformer reads from.
  landing_schemas = ["RAW", "CDC"]
}

resource "snowflake_resource_monitor" "this" {
  name            = "GLUE_POC_RM"
  credit_quota    = var.monthly_credit_quota
  frequency       = "MONTHLY"
  start_timestamp = "IMMEDIATELY"

  notify_triggers           = [50, 80]
  suspend_trigger           = 100
  suspend_immediate_trigger = 110
}

resource "snowflake_warehouse" "this" {
  name                = local.warehouse
  warehouse_size      = "XSMALL"
  auto_suspend        = 60
  auto_resume         = true
  initially_suspended = true
  max_cluster_count   = 1
  min_cluster_count   = 1
  resource_monitor    = snowflake_resource_monitor.this.fully_qualified_name
}

resource "snowflake_database" "this" {
  name                           = local.database
  data_retention_time_in_days    = 0
  drop_public_schema_on_creation = true
}

resource "snowflake_schema" "this" {
  for_each = toset(concat(local.landing_schemas, ["ANALYTICS"]))

  database = snowflake_database.this.name
  name     = each.value
}

resource "snowflake_account_role" "loader" {
  name    = "GLUE_POC_LOADER"
  comment = "Writes RAW and CDC (Spark, Kafka Connect)"
}

resource "snowflake_account_role" "transformer" {
  name    = "GLUE_POC_TRANSFORMER"
  comment = "Reads RAW and CDC, writes ANALYTICS (dbt)"
}

# Both roles can use the warehouse and database.
resource "snowflake_grant_privileges_to_account_role" "warehouse_usage" {
  for_each = {
    loader      = snowflake_account_role.loader.name
    transformer = snowflake_account_role.transformer.name
  }

  account_role_name = each.value
  privileges        = ["USAGE", "OPERATE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.this.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "database_usage" {
  for_each = {
    loader      = snowflake_account_role.loader.name
    transformer = snowflake_account_role.transformer.name
  }

  account_role_name = each.value
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.this.name
  }
}

# Loader: create objects in RAW/CDC. The Kafka connector creates tables, stages and pipes.
resource "snowflake_grant_privileges_to_account_role" "loader_schema" {
  for_each = toset(local.landing_schemas)

  account_role_name = snowflake_account_role.loader.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE STAGE", "CREATE PIPE"]

  on_schema {
    schema_name = snowflake_schema.this[each.value].fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "loader_future_tables" {
  for_each = toset(local.landing_schemas)

  account_role_name = snowflake_account_role.loader.name
  all_privileges    = true

  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.this[each.value].fully_qualified_name
    }
  }
}

# Transformer: read what the loader wrote.
resource "snowflake_grant_privileges_to_account_role" "transformer_landing_schema" {
  for_each = toset(local.landing_schemas)

  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = snowflake_schema.this[each.value].fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transformer_landing_tables" {
  for_each = toset(local.landing_schemas)

  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["SELECT"]

  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = snowflake_schema.this[each.value].fully_qualified_name
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "transformer_analytics_schema" {
  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["USAGE", "CREATE TABLE", "CREATE VIEW"]

  on_schema {
    schema_name = snowflake_schema.this["ANALYTICS"].fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transformer_analytics_objects" {
  for_each = toset(["TABLES", "VIEWS"])

  account_role_name = snowflake_account_role.transformer.name
  all_privileges    = true

  on_schema_object {
    future {
      object_type_plural = each.value
      in_schema          = snowflake_schema.this["ANALYTICS"].fully_qualified_name
    }
  }
}

# Admins keep visibility of everything these roles own.
resource "snowflake_grant_account_role" "to_sysadmin" {
  for_each = {
    loader      = snowflake_account_role.loader.name
    transformer = snowflake_account_role.transformer.name
  }

  role_name        = each.value
  parent_role_name = "SYSADMIN"
}

# The private key lives in Terraform state, which sits in a private, encrypted bucket.
resource "tls_private_key" "service" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "snowflake_service_user" "this" {
  name              = "GLUE_POC_SVC"
  default_role      = snowflake_account_role.loader.name
  default_warehouse = snowflake_warehouse.this.name
  comment           = "Pipelines (Spark, dbt, Kafka Connect); key-pair auth only"

  # Snowflake wants the key body without the PEM header, footer or newlines.
  rsa_public_key = join("", [for line in split("\n", trimspace(tls_private_key.service.public_key_pem)) : line if !startswith(line, "-----")])
}

resource "snowflake_grant_account_role" "to_service_user" {
  for_each = {
    loader      = snowflake_account_role.loader.name
    transformer = snowflake_account_role.transformer.name
  }

  role_name = each.value
  user_name = snowflake_service_user.this.name
}
