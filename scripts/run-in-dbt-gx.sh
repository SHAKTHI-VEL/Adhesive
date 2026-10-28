#!/usr/bin/env bash
# Runs a shell command in a one-off pod from the dbt-gx image (airflow namespace) with the Snowflake
# secret exposed as SNOWFLAKE_<key> plus the ingestion-env secret (OpenMetadata token, source credentials). Usage: run-in-dbt-gx.sh '<command>'
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/gop-poc.kubeconfig}"
account="$(aws sts get-caller-identity --query Account --output text)"
image="${account}.dkr.ecr.${AWS_REGION:-ap-south-1}.amazonaws.com/gop-dbt-gx:latest"
pod="dbt-gx-run-$RANDOM"
trap 'kubectl -n airflow delete pod "$pod" --ignore-not-found >/dev/null 2>&1 || true' EXIT

overrides="$(python3 - "$image" "$1" <<'PY'
import json, sys
image, command = sys.argv[1:3]
print(json.dumps({"spec": {
    "nodeSelector": {"karpenter.sh/nodepool": "general"},
    "containers": [{
        "name": "run", "image": image, "imagePullPolicy": "Always",
        "command": ["bash", "-c", command],
        "envFrom": [{"secretRef": {"name": "snowflake"}, "prefix": "SNOWFLAKE_"}, {"secretRef": {"name": "ingestion-env"}}],
        "resources": {"requests": {"cpu": "250m", "memory": "512Mi"}, "limits": {"memory": "1536Mi"}},
    }],
}}))
PY
)"

kubectl -n airflow run "$pod" --restart=Never --image="$image" --overrides="$overrides" >/dev/null
phase=""
until [ "$phase" = Succeeded ] || [ "$phase" = Failed ]; do
  sleep 5
  phase="$(kubectl -n airflow get pod "$pod" -o jsonpath='{.status.phase}')"
done
kubectl -n airflow logs "$pod"
echo "exit: $phase"
[ "$phase" = Succeeded ]
