---
name: glue-oss-pipelines
description: Use when building the data side of the Glue OSS POC — MySQL/Postgres sources and seed data, Hive Metastore + Iceberg, Spark images and SparkApplications (JDBC → Iceberg → Snowflake), Airflow DAGs and image, dbt, Great Expectations, OpenMetadata ingestion, and Debezium/Kafka Connect CDC into Snowflake.
---

# Data pipelines (the "Glue" part)

## Images (all amd64, pushed to ECR by `scripts/build-images.sh` with `docker buildx --platform linux/amd64`)
**`images/spark`:**
- Base: the official `apache/spark` 3.5.x python3 image (or `spark:3.5.x-scala2.12-java17-python3-ubuntu`).
- Add jars to `/opt/spark/jars/`. Download them in the Dockerfile from Maven Central with pinned versions and sha checks.
  - `mysql-connector-j`, `postgresql`
  - `iceberg-spark-runtime-3.5_2.12`, `iceberg-aws-bundle`
  - `hadoop-aws` (**must match the Hadoop version bundled in the Spark image**) plus the matching AWS SDK bundle
  - `spark-snowflake_2.12` (a build for Spark 3.5) plus `snowflake-jdbc`
- Copy `pipelines/spark_jobs/` to `/opt/jobs/`.

**`images/airflow`:**
- Base: `apache/airflow:<3.x pinned>-python3.11`.
- Install `apache-airflow-providers-cncf-kubernetes` and `apache-airflow-providers-snowflake` (optionally openlineage), using the official constraints file.
- Copy `pipelines/dags/` to `/opt/airflow/dags/`.

**`images/dbt-gx`:**
- Base: `python:3.11-slim`.
- Install `dbt-snowflake`, `great_expectations` (GX Core), `snowflake-connector-python`, and `openmetadata-ingestion[mysql,postgres,snowflake,airflow]`.
- **The openmetadata-ingestion version must match the OpenMetadata server version.**
- Copy `pipelines/dbt`, `pipelines/gx`, and `pipelines/openmetadata`.

## Sources
**MySQL** (`sources` ns, StatefulSet with official `mysql:8.4`):
- Command args: `--binlog-format=ROW --binlog-row-image=FULL --gtid-mode=ON --enforce-gtid-consistency=ON --server-id=1`.
- An init SQL ConfigMap mounted in `/docker-entrypoint-initdb.d`:
  - Creates DB `shop` with tables `customers`, `products`, `orders`, each with `id BIGINT AUTO_INCREMENT PK` and `updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP`.
  - Creates the users `app`, `debezium` (REPLICATION SLAVE, REPLICATION CLIENT, SELECT, RELOAD on `*.*`), and `exporter`.

**Postgres** (CNPG `Cluster` `pg-source`):
- DB `ops` with tables `payments`, `shipments`, `inventory`, each with `updated_at timestamptz` and a trigger to bump it.
- Create `PUBLICATION dbz_pub FOR TABLE ...`. The role `debezium` gets REPLICATION LOGIN plus SELECT.

**Seed Job:** a Python Job (Faker) inserting about 5k customers, 500 products, 20k orders, and matching payments/shipments. `orders.id` must equal `payments.order_id` so the dbt joins work.

**Data generator Deployment** (replicas 0 by default): every 2s, insert one new order plus payment, and update one random shipment status.

## Catalog: Hive Metastore + Iceberg
- HMS 4.x standalone (`apache/hive:4.x` with `SERVICE_NAME=metastore`, DB type postgres) on `platform-db`.
- Run `schematool -dbType postgres -initOrUpgradeSchema` (or `-initSchema` guarded by `-info`) in an init container.
- Service `hive-metastore.catalog:9083`. Configure `fs.s3a.aws.credentials.provider` for container credentials, so Pod Identity works through the default AWS SDK chain.

Spark Iceberg config (put it in the SparkApplication `sparkConf`):
```
spark.sql.extensions=org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions
spark.sql.catalog.lake=org.apache.iceberg.spark.SparkCatalog
spark.sql.catalog.lake.type=hive
spark.sql.catalog.lake.uri=thrift://hive-metastore.catalog:9083
spark.sql.catalog.lake.warehouse=s3://<lake-bucket>/warehouse
spark.sql.catalog.lake.io-impl=org.apache.iceberg.aws.s3.S3FileIO
spark.eventLog.enabled=true
spark.eventLog.dir=s3a://<spark-events-bucket>/
spark.hadoop.fs.s3a.aws.credentials.provider=software.amazon.awssdk.auth.credentials.DefaultCredentialsProvider   # verify the class for the pinned hadoop-aws (SDK v1 vs v2)
```

## Spark jobs (PySpark, in `pipelines/spark_jobs/`)
**`jdbc_to_iceberg.py --source mysql|pg --tables a,b,c --watermark-col updated_at`:**
1. Read the JDBC URL and creds from env (injected from K8s Secrets).
2. For each table, read `max_wm` from `lake.bronze._watermarks` (create it if missing: `source, table_name, wm timestamp`).
3. Read with `query = SELECT * FROM t WHERE updated_at > '<wm>'`. When the table has a numeric `id`, use `partitionColumn=id` with lower/upper bounds from a min/max query and `numPartitions=4`.
4. Write `lake.bronze.<source>_<table>` with `MERGE INTO` on `id` (create the table on first run with `writeTo().createOrReplace()`).
5. Upsert the new watermark and log row counts. Exit non-zero on failure.

**`iceberg_to_snowflake.py --tables ...`:**
- Read Iceberg tables (a full read is fine for the POC) and write with `format("snowflake")`, `mode("overwrite")` into `GLUE_POC.RAW.<SOURCE>_<TABLE>`.
- Connector options: `sfURL`, `sfUser`, `sfRole`, `sfWarehouse`, `sfDatabase`, `sfSchema=RAW`, and `pem_private_key` (the PEM body without header lines, from the Secret).

**SparkApplication template (`k8s/manifests/spark/sparkapp-template.yaml`):**
- `type: Python`, `sparkVersion: 3.5.x`, `mode: cluster`, image from ECR.
- `mainApplicationFile: local:///opt/jobs/<job>.py`.
- Driver: 500m/1g, serviceAccount `spark`, nodeSelector general.
- Executor: 2 instances, 1 core/2g, nodeSelector `workload: spark` plus the toleration.
- `restartPolicy: Never`, and `timeToLiveSeconds: 3600` so finished apps clean up.
- The env comes from the Secrets `mysql-app`, `pg-app`, and `snowflake`.

## Airflow DAGs (`pipelines/dags/`)
- `batch_mysql_pg_to_snowflake` (paused by default, `@hourly`, `catchup=False`):
  - `SparkKubernetesOperator` mysql → bronze and pg → bronze (parallel)
  - → `SparkKubernetesOperator` bronze → Snowflake RAW
  - → `KubernetesPodOperator` GX checkpoint
  - → `KubernetesPodOperator` `dbt build --target prod`
  - → `KubernetesPodOperator` `metadata ingest` ×4
  - The SparkKubernetesOperator should take `application_file` templated from the template above and wait for completion (check the operator signature for the pinned provider).
- `metadata_ingestion`: `metadata ingest -c /opt/om/<source>.yaml` for mysql, postgres, snowflake, and airflow (Airflow lineage via the Airflow DB or REST). The OM JWT token for the ingestion bot is stored in Secrets Manager after the first OM boot; document this manual step, or automate it with an OM API call.
- `cdc_health` (every 5 min): an HTTP check on `http://cdc-connect-api.streaming:8083/connectors?expand=status` that fails if any connector or task isn't RUNNING.
- `data_generator_toggle`: a param `replicas` (0/1) that patches the generator Deployment. Give Airflow's SA an RBAC Role in `sources` with patch rights on deployments/scale.
- Airflow's KubernetesExecutor and SA need RBAC in `spark` (sparkapplications CRUD) and in `airflow` (pods).

## dbt (`pipelines/dbt/`, profile via env vars + key-pair: `private_key_path` or `private_key`)
- `sources.yml` for RAW and CDC.
- Staging: `stg_customers`, `stg_orders`, `stg_payments`, `stg_shipments`.
- Mart: `fct_orders` (order_id, customer, amount, payment_status, shipment_status, updated_at).
- Tests: unique/not_null on keys, plus relationships from orders to customers.

## Great Expectations (GX Core, `pipelines/gx/`)
- A Snowflake datasource from env, and one checkpoint `raw_checkpoint` validating `RAW.MYSQL_ORDERS` (row count > 0, `id` not null and unique, `amount >= 0`) and `RAW.PG_PAYMENTS`.
- Exit non-zero on failure. Use the GX Core 1.x API, which differs from the old 0.x API; check the docs for the pinned version.

## CDC: Debezium + Kafka + Snowflake sink
- `KafkaConnect` `cdc-connect` builds plugins:
  - The `debezium-connector-mysql` and `debezium-connector-postgres` tar.gz from Maven Central (same Debezium version).
  - The `snowflake-kafka-connector` jar plus its dependencies.
  - Pin versions and checksums.
- Connector `mysql-cdc`:
  - `topic.prefix=mysql`, `database.include.list=shop`, `database.server.id=5400`.
  - `schema.history.internal.kafka.bootstrap.servers=<kafka>:9092`, `schema.history.internal.kafka.topic=schema-history.mysql`.
  - `snapshot.mode=initial`.
- Connector `pg-cdc`: `plugin.name=pgoutput`, `publication.name=dbz_pub`, `slot.name=dbz_slot`, `topic.prefix=pg`.
- Both use the `io.debezium.transforms.ExtractNewRecordState` SMT (`delete.handling.mode=rewrite`, `add.fields=op,source.ts_ms`) and the JSON converter with `schemas.enable=false`.
- Connector `snowflake-sink`:
  - `topics.regex=(mysql|pg)\..*`.
  - `snowflake.url.name`, `snowflake.user.name`, `snowflake.private.key`, `snowflake.role.name=GLUE_POC_LOADER`, `snowflake.database.name=GLUE_POC`, `snowflake.schema.name=CDC`.
  - `snowflake.ingestion.method=SNOWPIPE_STREAMING` if supported by the pinned version.
  - `snowflake.topic2table.map` maps each topic to a table such as `MYSQL_ORDERS`.
  - `buffer.flush.time=10`.
  - Use `value.converter=org.apache.kafka.connect.json.JsonConverter` (or the Snowflake converter, per the version docs).
- **Important:** if the Postgres replication slot is left behind when the connector is deleted, WAL grows. Teardown deletes the whole cluster anyway; just document it.

## Definition of done for the data side
1. Trigger `batch_mysql_pg_to_snowflake`; all tasks are green.
2. `SELECT COUNT(*) FROM GLUE_POC.ANALYTICS.FCT_ORDERS` > 0.
3. Scale up the generator; within about 60s, `GLUE_POC.CDC.MYSQL_ORDERS` grows.
4. OpenMetadata shows the MySQL, Postgres, and Snowflake services, plus Airflow pipeline lineage.
5. The Spark History Server lists the completed applications, and their logs are visible in Kibana.
