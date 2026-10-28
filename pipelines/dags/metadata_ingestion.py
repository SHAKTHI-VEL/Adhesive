"""On-demand OpenMetadata ingestion for every source, without running the batch pipeline."""
from datetime import datetime

from airflow.sdk import DAG

from glue_poc_common import OPENMETADATA_SOURCES, metadata_ingest_command, tool_pod

with DAG(
    dag_id="metadata_ingestion",
    schedule=None,
    is_paused_upon_creation=False,  # on-demand only: a paused DAG would never run, even when triggered
    start_date=datetime(2026, 1, 1),
    catchup=False,
    tags=["glue-poc", "catalog"],
) as dag:
    for source in OPENMETADATA_SOURCES:
        tool_pod(f"om_ingest_{source}", metadata_ingest_command(source))
