# 04-snowflake

Creates the Snowflake side of the POC: warehouse `GLUE_POC_WH` (XSMALL, 60 s auto-suspend) with a
monthly resource monitor, database `GLUE_POC` (schemas `RAW`, `CDC`, `ANALYTICS`), the roles
`GLUE_POC_LOADER` and `GLUE_POC_TRANSFORMER`, and the key-pair service user `GLUE_POC_SVC`. It writes
the service user's connection details and private key to the AWS secret `glue-oss-poc/snowflake`.

## One-time admin setup

Nothing below is committed. Keep the key outside the repository.

1. Generate an admin key pair:

   ```bash
   mkdir -p ~/.snowflake && cd ~/.snowflake
   openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -nocrypt -out snowflake_admin.p8
   openssl rsa -in snowflake_admin.p8 -pubout -out snowflake_admin.pub
   chmod 600 snowflake_admin.p8
   ```

2. Print the public key body (no header or footer) and register it on your user in a Snowsight worksheet:

   ```bash
   grep -v "PUBLIC KEY" ~/.snowflake/snowflake_admin.pub | tr -d '\n'; echo
   ```

   ```sql
   ALTER USER <your_user> SET RSA_PUBLIC_KEY='<body>';
   ```

3. Export the provider settings in the shell that runs Terraform:

   ```bash
   export SNOWFLAKE_ORGANIZATION_NAME="<org>"
   export SNOWFLAKE_ACCOUNT_NAME="<account>"
   export SNOWFLAKE_USER="<your_user>"
   export SNOWFLAKE_ROLE="ACCOUNTADMIN"
   export SNOWFLAKE_AUTHENTICATOR="SNOWFLAKE_JWT"
   export SNOWFLAKE_PRIVATE_KEY="$(cat ~/.snowflake/snowflake_admin.p8)"
   ```

4. Put the non-secret account names in `terraform.tfvars` (git-ignored; see variable names in `variables.tf`).

## Apply

```bash
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

## Notes

- The service user's private key is stored in Terraform state. The state bucket is private and encrypted.
- The resource monitor suspends the warehouse at 100% of `monthly_credit_quota` (default 20 credits).
- `scripts/teardown.sh` suspends the warehouse. Destroying this stage is optional; ask before dropping data.
