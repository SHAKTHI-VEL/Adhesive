"""Hourly batch: sources -> Iceberg bronze -> Snowflake RAW -> checks -> dbt -> OpenMetadata."""
from datetime import datetime, timedelta

from airflow.sdk import DAG

from glue_poc_common import (
    GX_COMMAND,
    dbt_with_lineage_command,
    metadata_ingest_command,
    spark_task,
    tool_pod,
)

MYSQL_TABLES = "customers,products,orders"
PG_TABLES = "payments,shipments,inventory"
LOAD_TABLES = ",".join(
    [f"mysql_{t}" for t in MYSQL_TABLES.split(",")] + [f"pg_{t}" for t in PG_TABLES.split(",")]
)

with DAG(
    dag_id="batch_mysql_pg_to_snowflake",
    schedule="@hourly",
    start_date=datetime(2026, 1, 1),
    catchup=False,
    is_paused_upon_creation=True,
    max_active_runs=1,
    # Spark submissions occasionally time out on the API server; one retry absorbs that.
    default_args={"retries": 1, "retry_delay": timedelta(minutes=1)},
    tags=["glue-poc", "batch"],
) as dag:
    ingest_mysql = spark_task(
        "ingest_mysql", "jdbc_to_iceberg.py", ["--source", "mysql", "--tables", MYSQL_TABLES]
    )
    ingest_pg = spark_task(
        "ingest_pg", "jdbc_to_iceberg.py", ["--source", "pg", "--tables", PG_TABLES]
    )
    load_snowflake = spark_task("load_snowflake", "iceberg_to_snowflake.py", ["--tables", LOAD_TABLES])
    quality_checks = tool_pod("gx_checkpoint", GX_COMMAND)
    # Also catalogues the Snowflake tables and dbt lineage, since it holds the dbt artifacts.
    transform = tool_pod("dbt_build", dbt_with_lineage_command())
    catalog = [tool_pod(f"om_ingest_{s}", metadata_ingest_command(s)) for s in ("mysql", "postgres", "airflow")]

    [ingest_mysql, ingest_pg] >> load_snowflake >> quality_checks >> transform >> catalog
