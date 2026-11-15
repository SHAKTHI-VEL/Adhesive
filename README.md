# Adhesive

**An open-source, Kubernetes-native replacement for AWS Glue, provisioned end to end with Terraform.**

Adhesive recreates the core of AWS Glue (Spark ETL jobs, workflows, a data catalog, crawlers and lineage, CDC streaming, and data quality) from open-source parts on Amazon EKS. It loads from MySQL and PostgreSQL into Snowflake. One command brings the whole stack up. Another tears it down to zero spend.

![Architecture](docs/architecture.png)

> Demo recording: [`docs/Screencast_20261018_160525.mp4`](docs/Screencast_20261018_160525.mp4)

---

## Why this project exists

Glue is convenient, but it is a black box with per-DPU pricing and limited control. I wanted to know what it takes to build the same capabilities from open components, and to do it in a way that is reproducible, observable, and cheap enough to run on a personal budget.

The constraints I set myself:

- **Everything is code.** Four Terraform stages plus Helm values. No console clicking.
- **One ALB** fronts every UI, with path-based routing.
- **No static credentials.** EKS Pod Identity for AWS access, External Secrets Operator for secrets, and key-pair auth for Snowflake.
- **Cost-disciplined.** Target under about $1/hour while running, nothing after teardown, and a script that audits for leftovers.

## Glue to open-source mapping

| AWS Glue capability | Adhesive component |
|---|---|
| ETL jobs (Spark) | Apache Spark 3.5 on the Kubeflow Spark Operator (`SparkApplication` CRDs) |
| Workflows and triggers | Apache Airflow 3 (official Helm chart, KubernetesExecutor) |
| Data Catalog | Hive Metastore backed by Postgres, with Apache Iceberg tables on S3 |
| Crawlers, discovery, lineage | OpenMetadata, with ingestion run as Airflow tasks |
| JDBC connections | Spark JDBC with credentials from External Secrets |
| Streaming and CDC | Debezium on Strimzi Kafka Connect, with the Snowflake Kafka Connector sink |
| Job bookmarks | Watermark table in Iceberg, with incremental reads |
| Data Quality | Great Expectations, run as Airflow tasks |
| Warehouse transforms | dbt Core (dbt-snowflake) |
| Job UI | Spark History Server |
| CloudWatch Metrics | Prometheus, Alertmanager, Grafana |
| CloudWatch Logs | Fluent Bit, Elasticsearch (ECK), Kibana |

## Data flows

**Batch (Glue ETL equivalent).** The Airflow DAG `batch_mysql_pg_to_snowflake` runs these steps:

1. Spark reads MySQL and Postgres over JDBC, incrementally, using a watermark.
2. It merges the data into Iceberg bronze tables on S3, cataloged in Hive Metastore.
3. A second Spark job loads the tables into Snowflake `RAW`.
4. Great Expectations validates the load.
5. dbt builds the `ANALYTICS` models, including the `fct_orders` mart.
6. OpenMetadata ingestion refreshes the catalog and lineage.

**CDC (Glue streaming equivalent).** A data generator writes to MySQL and Postgres. Debezium captures the changes into Kafka topics. The Snowflake Kafka Connector sinks them into `GLUE_POC.CDC.*`. The `cdc_health` DAG checks that every connector and task is `RUNNING`.

## Architecture highlights

- **Karpenter autoscaling.** A small on-demand system node group runs controllers. Everything else runs on Karpenter-provisioned nodes, spot first with on-demand fallback. A dedicated tainted spot pool runs Spark executors. Pool limits cap the worst-case spend.
- **ALB owned by Terraform, not by an Ingress.** Target groups and listener rules are Terraform resources. Services attach through the AWS Load Balancer Controller's `TargetGroupBinding`. This gives two benefits:
  - The ALB hostname is known at plan time, so each UI's base URL can be configured with no second apply.
  - `terraform destroy` removes the ALB cleanly, so there is no orphaned controller-created load balancer to block VPC deletion.
- **Staged Terraform.** Four stages (`00-bootstrap` through `04-snowflake`) keep the Helm and Kubernetes providers from depending on a cluster that does not exist yet.
- **Secrets without static keys.** Terraform generates the passwords into AWS Secrets Manager. External Secrets Operator syncs them into the cluster. The Snowflake service user authenticates with an RSA key pair.
- **Full observability.** Grafana dashboards (cluster and Karpenter, CNPG, Elasticsearch, Kafka), Prometheus alert rules, and Kibana saved searches ship as code.

![Infrastructure](docs/architecture-infra-aws.png)

## Tech stack

| Layer | Tools |
|---|---|
| Cloud and IaC | AWS (EKS, VPC, ALB, S3, ECR, Secrets Manager, IAM Pod Identity), Terraform, Helm |
| Compute and scaling | Kubernetes, Karpenter, EKS managed node group |
| Processing | Apache Spark 3.5 (PySpark), Spark Operator, Apache Iceberg, Hive Metastore |
| Orchestration | Apache Airflow 3 |
| Streaming | Kafka (Strimzi, KRaft), Debezium, Kafka Connect, Snowflake Kafka Connector |
| Warehouse | Snowflake, dbt Core |
| Data quality and governance | Great Expectations, OpenMetadata |
| Operational databases | MySQL 8.4, PostgreSQL (CloudNativePG) |
| Observability | Prometheus, Alertmanager, Grafana, Fluent Bit, Elasticsearch, Kibana |

Pinned chart versions include kube-prometheus-stack 92.10.1, Karpenter 1.15.0, Airflow chart 1.22.0, Strimzi 1.3.0, Spark Operator 2.5.2, ECK 3.5.0, and OpenMetadata 2.0.5. See `terraform/*/` and `scripts/fetch-charts.sh` for the full set.

## Repository layout

```
terraform/
  00-bootstrap/   # state bucket (native S3 locking) and AWS Budget alerts
  01-infra/       # VPC, EKS, Karpenter IAM/SQS, ALB + target groups + rules, ECR, S3, Pod Identity, secrets
  02-platform/    # Helm: LB controller, Karpenter + NodePools, ESO, operators, monitoring, logging
  03-data/        # sources, Kafka/Connect, Hive Metastore, Spark, Airflow, OpenMetadata
  04-snowflake/   # warehouse, resource monitor, databases, roles, key-pair service user
images/           # Dockerfiles: spark, airflow, dbt-gx
pipelines/
  dags/           # batch, CDC health, metadata ingestion, generator toggle
  spark_jobs/     # jdbc_to_iceberg.py, iceberg_to_snowflake.py
  dbt/            # staging models and the fct_orders mart, with tests
  gx/             # Great Expectations checkpoint runner
  openmetadata/   # ingestion configs (mysql, postgres, snowflake, airflow, dbt)
  seed/           # e-commerce seed data and CDC data generator
k8s/
  values/         # one Helm values file per release
  manifests/      # raw YAML: sources, Kafka, connectors, Spark templates, alerts
  dashboards/     # Grafana dashboard JSON
scripts/          # up, teardown, smoke-test, cost-check, image builds, helpers
docs/             # architecture diagrams (draw.io sources + PNG/SVG) and demo recording
```

## Running it

### Prerequisites

`terraform` (1.10 or newer), `aws` CLI with credentials, `kubectl`, `helm`, `docker` with buildx, `jq`, and `curl`. You also need a Snowflake account (a trial works) and a service identity for the Terraform provider. See [`terraform/04-snowflake/README.md`](terraform/04-snowflake/README.md).

### Configure

Each stage reads a `terraform.tfvars` (git-ignored). `terraform/00-bootstrap/terraform.tfvars.example` shows the shape. At minimum, set `owner`, `allowed_cidrs` (the ALB accepts traffic only from these CIDRs), and the budget `alert_email`.

### Up, demo, down

```bash
scripts/up.sh          # applies stages 00 to 04 in order, building images and seeding data. Prompts before each apply.
scripts/smoke-test.sh  # checks every ALB path and target group, the Debezium connectors, a Spark job, and Snowflake
scripts/teardown.sh    # ordered destroy
scripts/cost-check.sh  # lists any billable resource still alive. It never deletes anything.
```

The smoke test prints each UI URL, plus the command to fetch its credentials:

| Path | Service |
|---|---|
| `/` | OpenMetadata |
| `/airflow/` | Airflow |
| `/grafana/` | Grafana |
| `/prometheus/`, `/alertmanager/` | Prometheus, Alertmanager |
| `/kibana/` | Kibana |
| `/spark-history/` | Spark History Server |
| `/kafka-ui/` | Kafka UI |

## Cost

The estimates below are planning figures for `ap-south-1`, not measured bills.

| Item | Approx. $/hour |
|---|---|
| EKS control plane | 0.10 |
| 2x t3.large system nodes | 0.18 |
| 2-3 spot nodes | 0.15-0.30 |
| NAT gateway | 0.06 |
| ALB | 0.03 |
| EBS and public IPv4 | 0.02 |
| **Total** | **about $0.55-0.70** |

The stack is designed to be brought up for a session and torn down the same day. Snowflake uses an X-Small warehouse with 60-second auto-suspend and a resource monitor that caps credits. The AWS Budget alerts at 20%, 50%, 80%, and 100% of a monthly limit.

## Status and scope

Verified end to end: a cold `up.sh` followed by the smoke test and a full teardown, with `cost-check.sh` reporting nothing billable afterward.

Deliberately out of scope for this proof of concept: HTTPS and custom domains, SSO for the UIs, multi-AZ HA and backups for stateful services, and CI/CD.

## What I would do next

- Add HTTPS via ACM and a custom domain, and put SSO in front of the UIs.
- Add a CI pipeline for `terraform validate`, image builds, and DAG tests.
- Add backups and multi-AZ replicas for the stateful services.
