---
name: demo-runbook
description: Use when writing or running scripts/up.sh, smoke-test.sh, teardown.sh or cost-check.sh, when preparing or recording the demo video, or whenever the user asks to bring the platform up, tear it down, or check for leftover AWS/Snowflake costs.
---

# Up → demo → teardown runbook

## Ground rules
- Every script uses `set -euo pipefail` and prints each step. It must be safe to re-run (idempotent).
- Any `apply` or `destroy` prompts `Proceed? [y/N]`, unless `AUTO_APPROVE=1` is set. When Claude Code runs these, **ask the user in chat first**.
- Required env: `AWS_PROFILE` (or credentials), `AWS_REGION=ap-south-1`, `TF_VAR_allowed_cidrs` (default: auto-detect via `curl -s https://checkip.amazonaws.com`/32), `TF_VAR_owner`, `TF_VAR_alert_email`, plus the Snowflake admin env vars. Check them at the start and fail fast.

## scripts/up.sh
1. Check tools: `terraform`/`tofu`, `aws`, `kubectl`, `helm`, `docker` with buildx, and `jq`.
2. `00-bootstrap`: init + apply (only if the state bucket doesn't already exist).
3. `01-infra`: init, plan, prompt, apply. Then `aws eks update-kubeconfig --name <cluster> --alias glue-poc`.
4. `scripts/build-images.sh`: ECR login, then buildx and push spark, airflow, and dbt-gx tagged with the git short SHA (or a timestamp). Write the tags to `terraform/03-data/images.auto.tfvars.json`.
5. `02-platform`: apply, then wait for operators (`kubectl wait --for=condition=Available deploy --all -n <ns> --timeout=10m`).
6. `04-snowflake`: apply. It runs before 03 because 03 consumes the Snowflake secret.
7. `03-data`: apply, then wait for CNPG clusters Ready, Kafka Ready, KafkaConnect Ready, and the Airflow and OpenMetadata deployments Available.
8. Run `scripts/seed-data.sh` (create the Job, then wait for completion).
9. Run `scripts/smoke-test.sh`.
10. Print the elapsed time and the estimated running cost per hour.

## scripts/smoke-test.sh
- `ALB=$(terraform -chdir=terraform/01-infra output -raw alb_dns_name)`.
- For each path (`/grafana/`, `/prometheus/`, `/alertmanager/`, `/kibana/`, `/airflow/`, `/spark-history/`, `/kafka-ui/`, `/`), run `curl -s -o /dev/null -w '%{http_code}'` and expect 200 or 302. Print a table.
- Every ALB target group should be healthy (`aws elbv2 describe-target-health`).
- Kafka Connect: `kubectl -n streaming exec ... curl localhost:8083/connectors?expand=status` → all RUNNING.
- Spark Pi: apply a `SparkApplication` using the `spark-examples` jar, wait for `COMPLETED`, then delete it.
- Snowflake: a one-off pod runs `SELECT CURRENT_VERSION()`.
- Print the UI URLs and how to fetch each credential:
  - Grafana admin, Airflow admin, and Kafka UI (none) from Secrets Manager / K8s secrets.
  - Kibana `elastic` from `kubectl -n logging get secret logs-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d`.
  - OpenMetadata default admin (tell the user to change it).

## scripts/teardown.sh (order matters)
1. Prompt for confirmation, showing the cluster name and region.
2. `kubectl` actions (skip with a warning if the cluster is unreachable):
   1. Scale the data generator to 0, then delete `KafkaConnector`s. This drops the Postgres replication slot cleanly.
   2. Delete `SparkApplication`s in `spark`.
   3. Delete the Karpenter NodePools (`kubectl delete nodepool --all`), then wait until `kubectl get nodes -l karpenter.sh/nodepool` is empty (timeout 10m). **This prevents orphaned EC2 instances, which Terraform doesn't track.**
   4. Delete the StatefulSet/CNPG/Kafka/ES PVCs so the EBS CSI driver deletes the volumes (`kubectl delete pvc --all -A --wait`).
3. Snowflake: `ALTER WAREHOUSE GLUE_POC_WH SUSPEND` via snowsql, or Python with the admin env. Ask whether to also destroy 04; the default is to keep it.
4. Run `terraform destroy` in this order: `03-data` → `02-platform` → `01-infra`. If 03/02 fail because the cluster is gone, `terraform state rm` the k8s/helm resources, then continue to 01.
5. Keep `00-bootstrap` (state bucket + budget cost almost nothing); remove it only with `--all`.
6. Run `scripts/cost-check.sh`.

## scripts/cost-check.sh
Fail if any of these remain in ap-south-1:
- `aws resourcegroupstaggingapi get-resources --tag-filters Key=project,Values=glue-oss-poc`, excluding the state bucket and budget.
- EC2 instances with `karpenter.sh/nodepool` or `project=glue-oss-poc` tags in states pending, running, stopping, or stopped.
- EBS volumes with `kubernetes.io/created-for/pvc/name` or the project tag, in state `available`.
- NAT gateways (non-deleted), unattached EIPs, ALBs/NLBs with names starting `gop-` or `k8s-`, and EKS clusters.
- ENIs left in the VPC (these block VPC deletion; often from LBC or vpc-cni). Print them.
- Print "✅ Nothing billable left" or list the leftovers with delete commands. Never auto-delete.

## Demo video script (about 10–15 minutes)
1. **Architecture (1 min):** show plan.md section 3 and the Glue → OSS mapping table.
2. **Infra as code (1 min):** the `terraform/` stages, and `terraform -chdir=terraform/01-infra output` showing the single ALB DNS.
3. **Karpenter (1 min):** `kubectl get nodepools,nodes -L karpenter.sh/capacity-type,node.kubernetes.io/instance-type`.
4. **Airflow (`/airflow`, 3 min):** unpause and trigger `batch_mysql_pg_to_snowflake`, then show the Graph view while it runs.
5. **Karpenter scaling:** while Spark runs, show new spot nodes joining the `spark` pool.
6. **Spark History (`/spark-history`):** the completed job's stages.
7. **Snowflake UI:** `RAW`, `ANALYTICS.FCT_ORDERS` rows, and the query history.
8. **CDC (2 min):** trigger `data_generator_toggle` with replicas=1, open Kafka UI (`/kafka-ui`) to show messages flowing, then run `SELECT COUNT(*)` in `CDC.MYSQL_ORDERS` twice, about 30s apart.
9. **OpenMetadata (`/`, 1 min):** search `fct_orders` and show the lineage graph.
10. **Grafana (`/grafana`, 2 min):** the "Glue POC Overview", Karpenter, Spark, and Kafka dashboards. In `/alertmanager`, show an alert after pausing the Snowflake sink connector.
11. **Kibana (`/kibana`, 1 min):** the "Spark driver errors" and "Debezium connector logs" saved searches.
12. **Teardown:** run `scripts/teardown.sh`, then `scripts/cost-check.sh` showing ✅.

**Pre-recording checklist:** run smoke-test.sh green, run the batch DAG once beforehand (warm caches, so Snowflake tables exist), suspend the Snowflake WH, close unrelated tabs, and bookmark every ALB path.
