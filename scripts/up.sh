#!/usr/bin/env bash
# Brings the whole platform up, stage by stage. Safe to re-run; each apply asks first
# (set AUTO_APPROVE=1 to skip prompts).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
started=$SECONDS

[ -z "${SNOWFLAKE_PRIVATE_KEY:-}" ] && [ -f "$HOME/.snowflake/env.sh" ] && source "$HOME/.snowflake/env.sh"

step "checking tools and environment"
require_tools terraform aws kubectl helm docker jq curl
docker buildx version >/dev/null || die "docker buildx is required"
aws sts get-caller-identity >/dev/null || die "AWS credentials are not configured"
# 00-bootstrap reads alert_email from its tfvars; the env var is only needed when that file lacks it.
grep -q '^alert_email' "$root/terraform/00-bootstrap/terraform.tfvars" 2>/dev/null \
  || : "${TF_VAR_alert_email:?set TF_VAR_alert_email (used by the 00-bootstrap budget)}"
for var in SNOWFLAKE_ORGANIZATION_NAME SNOWFLAKE_ACCOUNT_NAME SNOWFLAKE_USER SNOWFLAKE_ROLE SNOWFLAKE_AUTHENTICATOR SNOWFLAKE_PRIVATE_KEY; do
  [ -n "${!var:-}" ] || die "set $var (see terraform/04-snowflake/README.md)"
done
export TF_VAR_owner="${TF_VAR_owner:-$(grep -h '^owner' "$root/terraform/01-infra/terraform.tfvars" | cut -d'"' -f2)}"

account="$(aws sts get-caller-identity --query Account --output text)"
state_bucket="gop-tfstate-${account}-${AWS_REGION}"

if aws s3api head-bucket --bucket "$state_bucket" >/dev/null 2>&1; then
  step "00-bootstrap: state bucket exists, skipping"
else
  tf_apply 00-bootstrap
fi

tf_apply 01-infra
step "updating kubeconfig"
aws eks update-kubeconfig --name "$cluster_name" --alias glue-poc --kubeconfig "$KUBECONFIG" >/dev/null

# ECR repos now exist; 03-data and the Airflow pod template pull these images.
step "building and pushing images"
"$root/scripts/build-images.sh"

# Charts come from a local cache because GitHub release downloads time out inside Terraform.
step "fetching Helm charts"
"$root/scripts/fetch-charts.sh"

tf_apply 02-platform
step "waiting for operators"
for namespace in kube-system monitoring; do
  kubectl wait --for=condition=Available deploy --all -n "$namespace" --timeout=10m
done
kubectl -n logging wait --for=jsonpath='{.status.health}'=yellow elasticsearch/logs --timeout=10m \
  || kubectl -n logging wait --for=jsonpath='{.status.health}'=green elasticsearch/logs --timeout=10m

# Runs before 03-data because 03-data consumes the Snowflake secret.
tf_apply 04-snowflake

tf_apply 03-data
step "waiting for data platform"
kubectl -n platform-db wait --for=condition=Ready cluster.postgresql.cnpg.io --all --timeout=15m
kubectl -n sources wait --for=condition=Ready cluster.postgresql.cnpg.io --all --timeout=15m
kubectl -n streaming wait --for=condition=Ready kafka --all --timeout=15m
kubectl -n streaming wait --for=condition=Ready kafkaconnect --all --timeout=20m
kubectl -n airflow wait --for=condition=Available deploy --all --timeout=15m
kubectl -n catalog wait --for=condition=Available deploy --all --timeout=15m

"$root/scripts/seed-data.sh"
"$root/scripts/smoke-test.sh"

step "done in $(( (SECONDS - started) / 60 )) min"
echo "Estimated running cost: ~\$0.55-0.70/hour (EKS, system nodes, spot nodes, NAT, ALB). Run scripts/teardown.sh the same day."
