#!/usr/bin/env bash
# Ordered teardown. Usage: teardown.sh [--all]   (--all also destroys 00-bootstrap)
set -euo pipefail
source "$(dirname "$0")/lib.sh"
require_tools terraform aws kubectl jq
destroy_bootstrap=0
[ "${1:-}" = "--all" ] && destroy_bootstrap=1

confirm "This destroys cluster '$cluster_name' and all data in $AWS_REGION." || die "aborted"

tf_destroy() {
  step "terraform destroy: $1"
  terraform -chdir="$root/terraform/$1" init -input=false >/dev/null
  terraform -chdir="$root/terraform/$1" destroy -input=false -auto-approve
}

# Helm/Kubernetes resources cannot be destroyed once the cluster is gone, so drop them from state.
tf_destroy_k8s_stage() {
  # A previous run may already have emptied this stage; the providers cannot configure against nothing.
  if [ -z "$(terraform -chdir="$root/terraform/$1" state list 2>/dev/null | grep -v '^data\.')" ]; then
    echo "$1 has no resources left in state, skipping"; return 0
  fi
  tf_destroy "$1" && return 0
  warn "$1 destroy failed; removing Kubernetes/Helm resources from state and retrying"
  local address
  for address in $(terraform -chdir="$root/terraform/$1" state list | grep -E '^(helm_release|kubernetes_|kubectl_|random_|tls_|time_|null_)'); do
    terraform -chdir="$root/terraform/$1" state rm "$address" >/dev/null
  done
  tf_destroy "$1"
}

if kubectl get ns >/dev/null 2>&1; then
  step "stopping workloads"
  kubectl -n sources scale deploy/data-generator --replicas=0 || true
  # Deleting connectors lets Debezium drop the Postgres replication slot cleanly.
  kubectl -n streaming delete kafkaconnector --all --wait --timeout=2m || true
  kubectl -n spark delete sparkapplication --all --wait --timeout=2m || true

  # The query pod needs a general-pool node, so this must run before the NodePools are deleted. If a previous
  # run already deleted them there is nothing to schedule on, so skip.
  step "resetting Snowflake CDC tables and suspending the warehouse"
  if [ -n "$(kubectl get nodes -l karpenter.sh/nodepool -o name 2>/dev/null)" ]; then
    # The CDC tables are dropped too: the sink's Snowpipe Streaming channels remember Kafka offsets, and a
    # new stack's topics restart at 0, so leftover tables make the next sink silently discard new records.
    timeout 120 "$root/scripts/snowflake-query.sh" \
      "DROP TABLE IF EXISTS GLUE_POC.CDC.MYSQL_CUSTOMERS" "DROP TABLE IF EXISTS GLUE_POC.CDC.MYSQL_PRODUCTS" \
      "DROP TABLE IF EXISTS GLUE_POC.CDC.MYSQL_ORDERS" "DROP TABLE IF EXISTS GLUE_POC.CDC.PG_PAYMENTS" \
      "DROP TABLE IF EXISTS GLUE_POC.CDC.PG_SHIPMENTS" "DROP TABLE IF EXISTS GLUE_POC.CDC.PG_INVENTORY" 2>/dev/null \
      || warn "could not drop GLUE_POC.CDC.* tables; drop them before the next bring-up"
    # Suspending an already-suspended warehouse is an error in Snowflake, so it gets its own call.
    timeout 120 "$root/scripts/snowflake-query.sh" "ALTER WAREHOUSE GLUE_POC_WH SUSPEND" >/dev/null 2>&1 \
      || warn "GLUE_POC_WH not suspended by the script (likely already suspended; auto-suspend is 60s)"
  else
    warn "no general-pool nodes to run the Snowflake reset on; drop GLUE_POC.CDC.* before the next bring-up"
  fi

  # Single-replica stateful workloads have zero-disruption PDBs or karpenter.sh/do-not-disrupt pods,
  # which stall node draining forever. Everything here is destroyed anyway, so remove them first.
  step "removing stateful workloads and PodDisruptionBudgets that block node draining"
  kubectl delete cluster.postgresql.cnpg.io --all -A --wait --timeout=5m || true
  kubectl -n streaming delete kafka,kafkanodepool,kafkaconnect --all --wait --timeout=5m || true
  kubectl -n logging delete kibana,elasticsearch --all --wait --timeout=5m || true
  kubectl -n sources delete statefulset --all --wait --timeout=5m || true
  kubectl delete pdb --all -A || true

  step "deleting Karpenter nodepools (Terraform does not track their EC2 instances)"
  kubectl delete nodepool --all --wait --timeout=5m || true
  deadline=$((SECONDS + 600))
  while [ -n "$(kubectl get nodes -l karpenter.sh/nodepool -o name 2>/dev/null)" ]; do
    [ $SECONDS -lt $deadline ] || die "Karpenter nodes still present after 10m; do not continue (orphaned EC2)"
    sleep 15
  done

  step "deleting PVCs so the EBS CSI driver removes the volumes"
  kubectl delete pvc --all -A --wait --timeout=10m || warn "some PVCs did not delete"
else
  warn "cluster unreachable; skipping kubectl cleanup"
fi

# The ingestion-bot token is created outside Terraform (om-bot-token.sh).
aws secretsmanager delete-secret --secret-id glue-oss-poc/openmetadata --force-delete-without-recovery >/dev/null 2>&1 || true

tf_destroy_k8s_stage 03-data
tf_destroy_k8s_stage 02-platform
tf_destroy 01-infra

if [ "${AUTO_APPROVE:-0}" != 1 ]; then
  read -r -p "Also destroy the Snowflake objects (04-snowflake)? Default keeps them. [y/N] " answer
  [[ "$answer" =~ ^[Yy]$ ]] && tf_destroy 04-snowflake
fi
[ "$destroy_bootstrap" = 1 ] && tf_destroy 00-bootstrap

"$root/scripts/cost-check.sh"
