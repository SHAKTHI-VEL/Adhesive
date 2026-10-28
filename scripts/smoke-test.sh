#!/usr/bin/env bash
# End-to-end checks against the running platform. Exits non-zero if any check fails.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
require_tools terraform aws kubectl jq curl
failures=0
fail() { warn "$*"; failures=$((failures + 1)); }

alb="$(alb_dns)"

step "ALB paths (http://$alb)"
printf '%-18s %s\n' PATH STATUS
for path in /grafana/ /prometheus/ /alertmanager/ /kibana/ /airflow/ /spark-history/ /kafka-ui/ /; do
  code="$(curl -s -o /dev/null -m 15 -w '%{http_code}' "http://$alb$path" || true)"
  printf '%-18s %s\n' "$path" "$code"
  [[ "$code" == 200 || "$code" == 302 ]] || fail "$path returned $code"
done

step "ALB target health"
while read -r name arn; do
  unhealthy="$(aws elbv2 describe-target-health --target-group-arn "$arn" \
    --query "length(TargetHealthDescriptions[?TargetHealth.State!='healthy'])" --output text)"
  total="$(aws elbv2 describe-target-health --target-group-arn "$arn" --query 'length(TargetHealthDescriptions)' --output text)"
  echo "$name: $((total - unhealthy))/$total healthy"
  { [ "$total" -gt 0 ] && [ "$unhealthy" -eq 0 ]; } || fail "target group $name is not healthy"
done < <(terraform -chdir="$root/terraform/01-infra" output -json target_group_arns | jq -r 'to_entries[] | "\(.key) \(.value)"')

step "Kafka Connect connectors"
status="$(kubectl -n streaming exec cdc-connect-0 -- curl -s 'localhost:8083/connectors?expand=status')"
echo "$status" | jq -r 'to_entries[] | "\(.key): connector=\(.value.status.connector.state) tasks=\([.value.status.tasks[].state] | join(","))"'
[ "$(echo "$status" | jq '[.. | .state? // empty | select(. != "RUNNING")] | length')" -eq 0 ] \
  && [ "$(echo "$status" | jq 'length')" -gt 0 ] || fail "a connector or task is not RUNNING"

step "Spark Pi"
"$root/scripts/run-spark-job.sh" smoke-spark-pi spark_pi.py || fail "Spark Pi did not complete"
kubectl -n spark delete sparkapplication smoke-spark-pi --ignore-not-found >/dev/null

step "Snowflake connectivity"
"$root/scripts/snowflake-query.sh" "SELECT CURRENT_VERSION()" || fail "Snowflake query failed"

step "UI URLs and credentials"
cat <<URLS
Grafana       http://$alb/grafana/        aws secretsmanager get-secret-value --secret-id glue-oss-poc/grafana --query SecretString --output text | jq -r .admin_password
Prometheus    http://$alb/prometheus/     (no auth)
Alertmanager  http://$alb/alertmanager/   (no auth)
Kibana        http://$alb/kibana/         user elastic: kubectl -n logging get secret logs-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d
Airflow       http://$alb/airflow/        aws secretsmanager get-secret-value --secret-id glue-oss-poc/airflow --query SecretString --output text | jq -r .admin_password
Spark History http://$alb/spark-history/  (no auth)
Kafka UI      http://$alb/kafka-ui/       (no auth)
OpenMetadata  http://$alb/                admin@open-metadata.org / admin  (change this)
URLS

[ "$failures" -eq 0 ] && echo "Smoke test passed." || { echo "$failures check(s) failed." >&2; exit 1; }
