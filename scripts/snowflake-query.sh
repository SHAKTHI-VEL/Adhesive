#!/usr/bin/env bash
# Runs SQL against Snowflake from a one-off pod, using the cluster's `snowflake` secret
# (the GLUE_POC_LOADER service user). Usage: snowflake-query.sh "SELECT ..." ["SELECT ..."]
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/gop-poc.kubeconfig}"
pod="sf-query-$RANDOM"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"; kubectl -n spark delete pod "$pod" configmap/"$pod" --ignore-not-found >/dev/null 2>&1 || true' EXIT

cat > "$scratch/query.py" <<'PY'
import os, sys, snowflake.connector
from cryptography.hazmat.primitives import serialization

key = serialization.load_pem_private_key(os.environ["SF_KEY"].encode(), None)
der = key.private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
conn = snowflake.connector.connect(account=os.environ["SF_ACCOUNT"], user=os.environ["SF_USER"], private_key=der,
    role=os.environ["SF_ROLE"], warehouse=os.environ["SF_WH"], database=os.environ["SF_DB"])
cur = conn.cursor()
for sql in open('/q/queries.sql').read().split(';;\n'):
    if not sql.strip():
        continue
    cur.execute(sql)
    for row in cur.fetchall():
        print(row)
conn.close()
PY

# Queries travel as a file so quoting in the SQL cannot break the pod spec.
for sql in "$@"; do printf '%s;;\n' "$sql"; done > "$scratch/queries.sql"

kubectl -n spark create configmap "$pod" --from-file=query.py="$scratch/query.py" --from-file=queries.sql="$scratch/queries.sql" >/dev/null
secret_env() { printf '{"name":"%s","valueFrom":{"secretKeyRef":{"name":"snowflake","key":"%s"}}}' "$1" "$2"; }
overrides=$(cat <<JSON
{"spec":{"nodeSelector":{"karpenter.sh/nodepool":"general"},"volumes":[{"name":"q","configMap":{"name":"$pod"}}],
"containers":[{"name":"q","image":"python:3.12-slim","command":["sh","-c","pip install -q snowflake-connector-python cryptography >/dev/null 2>&1 && python -W ignore /q/query.py"],
"volumeMounts":[{"name":"q","mountPath":"/q"}],
"env":[$(secret_env SF_KEY private_key),$(secret_env SF_ACCOUNT account),$(secret_env SF_USER user),$(secret_env SF_ROLE role),$(secret_env SF_WH warehouse),$(secret_env SF_DB database)]}]}}
JSON
)
kubectl -n spark run "$pod" --restart=Never --image=python:3.12-slim --overrides="$overrides" >/dev/null
phase=""
until [ "$phase" = Succeeded ] || [ "$phase" = Failed ]; do sleep 5; phase="$(kubectl -n spark get pod "$pod" -o jsonpath='{.status.phase}')"; done
kubectl -n spark logs "$pod"
[ "$phase" = Succeeded ]
