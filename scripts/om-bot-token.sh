#!/usr/bin/env bash
# Stores the OpenMetadata ingestion-bot JWT in AWS Secrets Manager (glue-oss-poc/openmetadata) so the
# Airflow ingestion tasks can authenticate. Run once after OpenMetadata first boots. Never prints the token.
# Uses the default admin account (admin@open-metadata.org / admin) unless OM_ADMIN_PASSWORD is set.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
region="${AWS_REGION:-ap-south-1}"
alb="$(terraform -chdir="$root/terraform/01-infra" output -raw alb_dns_name)"
api="http://${alb}/api/v1"
password_b64="$(printf '%s' "${OM_ADMIN_PASSWORD:-admin}" | base64)"

admin_token="$(curl -fsS -X POST "$api/users/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"admin@open-metadata.org\",\"password\":\"$password_b64\"}" | python3 -c 'import sys,json;print(json.load(sys.stdin)["accessToken"])')"

bot_user_id="$(curl -fsS "$api/bots/name/ingestion-bot" -H "Authorization: Bearer $admin_token" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["botUser"]["id"])')"

bot_token="$(curl -fsS "$api/users/auth-mechanism/$bot_user_id" -H "Authorization: Bearer $admin_token" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["config"]["JWTToken"])')"

secret="$(python3 -c 'import json,sys;print(json.dumps({"jwt_token": sys.argv[1]}))' "$bot_token")"
if aws secretsmanager describe-secret --region "$region" --secret-id glue-oss-poc/openmetadata >/dev/null 2>&1; then
  aws secretsmanager put-secret-value --region "$region" --secret-id glue-oss-poc/openmetadata --secret-string "$secret" >/dev/null
else
  aws secretsmanager create-secret --region "$region" --name glue-oss-poc/openmetadata --secret-string "$secret" \
    --tags Key=project,Value=glue-oss-poc Key=ttl,Value=demo >/dev/null
fi
echo "stored ingestion-bot token in glue-oss-poc/openmetadata (${#bot_token} chars)"
