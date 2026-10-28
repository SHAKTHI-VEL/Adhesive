"""Turn the demo data generator on (1) or off (0) by scaling its Deployment."""
from datetime import datetime

from airflow.sdk import DAG, Param, get_current_context, task

with DAG(
    dag_id="data_generator_toggle",
    schedule=None,
    is_paused_upon_creation=False,  # on-demand only: a paused DAG would never run, even when triggered
    start_date=datetime(2026, 1, 1),
    catchup=False,
    params={"replicas": Param(0, type="integer", enum=[0, 1], description="1 starts the generator, 0 stops it")},
    tags=["glue-poc", "demo"],
) as dag:

    @task
    def scale_generator():
        from kubernetes import client, config

        replicas = int(get_current_context()["params"]["replicas"])
        config.load_incluster_config()
        client.AppsV1Api().patch_namespaced_deployment_scale(
            name="data-generator", namespace="sources", body={"spec": {"replicas": replicas}}
        )
        print(f"data-generator scaled to {replicas}")

    scale_generator()
