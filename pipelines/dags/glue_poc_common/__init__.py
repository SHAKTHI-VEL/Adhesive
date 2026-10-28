"""Helpers shared by the Glue POC DAGs."""
import copy
import os
from pathlib import Path

import yaml
from kubernetes.client import models as k8s

from airflow.providers.cncf.kubernetes.operators.pod import KubernetesPodOperator
from airflow.providers.cncf.kubernetes.operators.spark_kubernetes import SparkKubernetesOperator

SPARK_NAMESPACE = "spark"
AIRFLOW_NAMESPACE = "airflow"
SPARK_TEMPLATE = Path("/opt/airflow/spark/sparkapp-template.yaml")
GENERAL_POOL = {"karpenter.sh/nodepool": "general"}

# Quiet GX's progress bars (written to stderr with carriage returns) without hiding real errors.
GX_COMMAND = (
    "/opt/gx-venv/bin/python /opt/gx/run_checkpoint.py "
    "2> >(tr '\\r' '\\n' | grep -v 'Calculating Metrics' >&2)"
)
DBT_COMMAND = "cd /opt/dbt && dbt build --target prod"


def spark_application(name, job_file, args):
    """Render the shared SparkApplication template for one job."""
    text = SPARK_TEMPLATE.read_text()
    for placeholder, value in {
        "app_name": name,
        "spark_image": os.environ["SPARK_IMAGE"],
        "job_file": job_file,
        "lake_bucket": os.environ["LAKE_BUCKET"],
        "events_bucket": os.environ["EVENTS_BUCKET"],
    }.items():
        text = text.replace("{{ %s }}" % placeholder, value)
    body = yaml.safe_load(text)
    body["spec"]["arguments"] = list(args)
    return body


def spark_task(task_id, job_file, args):
    return SparkKubernetesOperator(
        task_id=task_id,
        namespace=SPARK_NAMESPACE,
        name=task_id.replace("_", "-"),
        template_spec=copy.deepcopy(spark_application(task_id.replace("_", "-"), job_file, args)),
        get_logs=True,
        delete_on_termination=True,
        startup_timeout_seconds=900,
    )


def tool_pod(task_id, command):
    """Run a command in the dbt-gx image with the Snowflake and ingestion secrets as env vars."""
    return KubernetesPodOperator(
        task_id=task_id,
        name=task_id.replace("_", "-"),
        namespace=AIRFLOW_NAMESPACE,
        image=os.environ["DBT_GX_IMAGE"],
        image_pull_policy="Always",
        cmds=["bash", "-c"],
        arguments=[command],
        env_from=[
            k8s.V1EnvFromSource(secret_ref=k8s.V1SecretEnvSource(name="snowflake"), prefix="SNOWFLAKE_"),
            k8s.V1EnvFromSource(secret_ref=k8s.V1SecretEnvSource(name="ingestion-env")),
        ],
        container_resources=k8s.V1ResourceRequirements(
            requests={"cpu": "250m", "memory": "512Mi"}, limits={"memory": "1536Mi"}
        ),
        node_selector=GENERAL_POOL,
        get_logs=True,
        on_finish_action="delete_pod",
        startup_timeout_seconds=600,
    )


def metadata_ingest_command(source):
    """envsubst fills ${VAR} placeholders in the workflow file, so no secret is stored in the image."""
    prefix = ""
    if source == "snowflake":
        prefix = (
            "export SNOWFLAKE_KEY_JSON=$(python -c "
            "'import json,os;print(json.dumps(os.environ[\"SNOWFLAKE_private_key\"]))') && "
        )
    return (
        f"{prefix}envsubst < /opt/om/{source}.yaml > /tmp/{source}.yaml "
        f"&& /opt/om-venv/bin/metadata ingest -c /tmp/{source}.yaml"
    )


OPENMETADATA_SOURCES = ["mysql", "postgres", "snowflake", "airflow"]


def dbt_with_lineage_command():
    """Build, then publish the dbt artifacts to OpenMetadata in the same pod.

    The artifacts (manifest, catalog, run results) only exist in this pod's filesystem, and the
    Snowflake tables must be catalogued before dbt can attach lineage to them.
    """
    return " && ".join([
        DBT_COMMAND,
        "dbt docs generate --target prod",
        metadata_ingest_command("snowflake"),
        metadata_ingest_command("dbt"),
    ])
