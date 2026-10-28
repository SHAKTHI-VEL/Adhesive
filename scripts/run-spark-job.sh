#!/usr/bin/env bash
# Renders the SparkApplication template for one job, submits it and waits for the result.
# Usage: run-spark-job.sh <app-name> <job-file> [job args...]
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/gop-poc.kubeconfig}"
name="$1"; job="$2"; shift 2

account="$(aws sts get-caller-identity --query Account --output text)"
region="${AWS_REGION:-ap-south-1}"
image="${account}.dkr.ecr.${region}.amazonaws.com/gop-spark:latest"
args_yaml="[$(printf '"%s",' "$@" | sed 's/,$//')]"

kubectl -n spark delete sparkapplication "$name" --ignore-not-found >/dev/null
sed -e "s|{{ app_name }}|$name|" -e "s|{{ spark_image }}|$image|" -e "s|{{ job_file }}|$job|" \
    -e "s|{{ lake_bucket }}|gop-lake-${account}|" -e "s|{{ events_bucket }}|gop-spark-events-${account}|" \
    -e "s|arguments: \[\]|arguments: $args_yaml|" \
    "$root/k8s/manifests/spark/sparkapp-template.yaml" | kubectl apply -f - >/dev/null

state=""
until [ "$state" = COMPLETED ] || [ "$state" = FAILED ]; do
  sleep 10
  state="$(kubectl -n spark get sparkapplication "$name" -o jsonpath='{.status.applicationState.state}' 2>/dev/null || true)"
done
kubectl -n spark logs "${name}-driver" 2>/dev/null | grep -E "^(mysql|pg|done|FAILED)|Exception" | head -20 || true
echo "$name: $state"
[ "$state" = COMPLETED ]
