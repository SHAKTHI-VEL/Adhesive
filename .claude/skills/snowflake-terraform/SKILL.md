---
name: snowflake-terraform
description: Use when creating or changing Snowflake objects for the Glue OSS POC in terraform/04-snowflake — warehouse, resource monitor, database/schemas, roles and grants, the key-pair service user, and syncing Snowflake credentials into AWS Secrets Manager for Spark, Airflow, dbt and Kafka Connect.
---

# Snowflake via Terraform

## Provider and auth
- Provider `snowflakedb/snowflake`, pinned. Its resource names and fields changed a lot between versions, so **read the provider's docs and migration guide for the pinned version**. Use the non-deprecated resources (e.g. `snowflake_warehouse`, `snowflake_database`, `snowflake_schema`, `snowflake_account_role`, `snowflake_service_user`, `snowflake_grant_privileges_to_account_role`, `snowflake_grant_account_role`, `snowflake_resource_monitor`).
- Some resources may need `preview_features_enabled` in the provider block; check the docs.
- Terraform admin auth comes from env vars only: organization/account name, user, and `SNOWFLAKE_PRIVATE_KEY` (or `authenticator = "SNOWFLAKE_JWT"` with a key file). Use a dedicated admin user with key-pair auth.
- **Never commit credentials.** Document setup in `terraform/04-snowflake/README.md`: generate the admin key, run `ALTER USER ... SET RSA_PUBLIC_KEY=...` once in the Snowflake UI, then export the env vars.
- Run Terraform with role `ACCOUNTADMIN`, or with `SYSADMIN` plus `SECURITYADMIN` provider aliases. Prefer aliases if it stays simple.

## Objects
| Object | Settings |
|---|---|
| Warehouse `GLUE_POC_WH` | `warehouse_size = "XSMALL"`, `auto_suspend = 60`, `auto_resume = true`, `initially_suspended = true`, `max_cluster_count = 1` |
| Resource monitor `GLUE_POC_RM` | `credit_quota = 20`, monthly; triggers notify at 50/80, suspend at 100, suspend_immediate at 110; attached to the warehouse |
| Database `GLUE_POC` | `data_retention_time_in_days = 0` (cheaper; POC) |
| Schemas | `RAW`, `CDC`, `ANALYTICS` |
| Role `GLUE_POC_LOADER` | USAGE on WH/DB; USAGE, CREATE TABLE, CREATE STAGE, CREATE PIPE on RAW and CDC; ALL on future tables in RAW/CDC |
| Role `GLUE_POC_TRANSFORMER` | USAGE on WH/DB; SELECT on all/future tables in RAW/CDC; USAGE, CREATE TABLE, CREATE VIEW on ANALYTICS; ALL on future tables/views in ANALYTICS |
| Service user `GLUE_POC_SVC` | `snowflake_service_user` (TYPE=SERVICE, no password), `rsa_public_key` from `tls_private_key.svc.public_key_pem` (strip the header/footer and newlines), `default_role = GLUE_POC_LOADER`, `default_warehouse = GLUE_POC_WH` |
| Grants | both roles granted to `GLUE_POC_SVC`, and both roles granted to `SYSADMIN` so admins can see the objects |

The Snowflake Kafka Connector needs its role to own or have CREATE privileges on the CDC schema (it creates tables, stages, and pipes). Check the connector docs for the exact privilege list for the pinned version and grant it to `GLUE_POC_LOADER`.

## Key pair and secret hand-off
```hcl
resource "tls_private_key" "svc" { algorithm = "RSA"; rsa_bits = 2048 }

resource "aws_secretsmanager_secret" "snowflake" {
  name = "glue-oss-poc/snowflake"
  recovery_window_in_days = 0
}
resource "aws_secretsmanager_secret_version" "snowflake" {
  secret_id = aws_secretsmanager_secret.snowflake.id
  secret_string = jsonencode({
    account     = "<orgname>-<accountname>"   # account identifier
    url         = "<orgname>-<accountname>.snowflakecomputing.com"
    user        = "GLUE_POC_SVC"
    role        = "GLUE_POC_LOADER"
    transformer_role = "GLUE_POC_TRANSFORMER"
    warehouse   = "GLUE_POC_WH"
    database    = "GLUE_POC"
    private_key = tls_private_key.svc.private_key_pem_pkcs8
  })
}
```
- The private key exists in Terraform state, which is acceptable here because the state bucket is private and encrypted. Mention this to the user.
- An `ExternalSecret` in each consuming namespace (`spark`, `airflow`, `streaming`) projects the keys into a K8s Secret named `snowflake`.
- Spark connector: `pem_private_key` must be the PKCS8 body **without** the BEGIN/END lines and newlines. Do this transformation in the job code, not in the secret.
- dbt: `private_key` (the PEM string) or `private_key_path`.
- Kafka connector: `snowflake.private.key` is the body without the header and newlines.

## Cost and safety
- Never create a larger warehouse, multi-cluster, Snowpipe on S3 notifications, or search optimization.
- `scripts/teardown.sh` runs `ALTER WAREHOUSE GLUE_POC_WH SUSPEND`. Destroying stage 04 is optional, so data can stay for the video; ask the user.
- Verify the connection with a one-off pod: `python -c "import snowflake.connector ..." SELECT CURRENT_VERSION()`.
