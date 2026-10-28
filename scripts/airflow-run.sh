#!/usr/bin/env bash
# Triggers an Airflow DAG through the ALB, waits for the run to finish and prints each task's state.
# Usage: airflow-run.sh <dag_id> [timeout_seconds]   (default 1800)
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
region="${AWS_REGION:-ap-south-1}"
dag="$1"
timeout="${2:-1800}"
alb="$(terraform -chdir="$root/terraform/01-infra" output -raw alb_dns_name)"
api="http://${alb}/airflow/api/v2"

password="$(aws secretsmanager get-secret-value --region "$region" --secret-id glue-oss-poc/airflow \
  --query SecretString --output text | python3 -c 'import sys,json;print(json.load(sys.stdin)["admin_password"])')"
token="$(curl -fsS -X POST "http://${alb}/airflow/auth/token" -H 'Content-Type: application/json' \
  -d "{\"username\":\"admin\",\"password\":\"$password\"}" | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')"
call() { curl -fsS -H "Authorization: Bearer $token" -H 'Content-Type: application/json' "$@"; }

run_id="$(call -X POST "$api/dags/$dag/dagRuns" -d '{"logical_date": null}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["dag_run_id"])')"
echo "triggered $dag: $run_id"

deadline=$((SECONDS + timeout))
state=""
while [ "$SECONDS" -lt "$deadline" ]; do
  state="$(call "$api/dags/$dag/dagRuns/$run_id" | python3 -c 'import sys,json;print(json.load(sys.stdin)["state"])')"
  [ "$state" = success ] || [ "$state" = failed ] && break
  sleep 15
done

call "$api/dags/$dag/dagRuns/$run_id/taskInstances" | python3 -c '
import sys, json
for ti in sorted(json.load(sys.stdin)["task_instances"], key=lambda t: t.get("start_date") or ""):
    print("  %-28s %s" % (ti["task_id"], ti["state"]))'
echo "$dag: $state"
[ "$state" = success ]
