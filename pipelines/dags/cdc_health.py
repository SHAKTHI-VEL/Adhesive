"""Every 5 minutes: fail if any Kafka Connect connector or task is not RUNNING."""
import json
import urllib.request
from datetime import datetime

from airflow.sdk import DAG, task

CONNECT_URL = "http://cdc-connect-api.streaming:8083/connectors?expand=status"

with DAG(
    dag_id="cdc_health",
    schedule="*/5 * * * *",
    start_date=datetime(2026, 1, 1),
    catchup=False,
    is_paused_upon_creation=False,
    max_active_runs=1,
    tags=["glue-poc", "cdc"],
) as dag:

    @task
    def check_connectors():
        with urllib.request.urlopen(CONNECT_URL, timeout=15) as response:
            connectors = json.load(response)
        if not connectors:
            raise RuntimeError("Kafka Connect has no connectors")

        problems = []
        for name, info in connectors.items():
            status = info["status"]
            if status["connector"]["state"] != "RUNNING":
                problems.append(f"{name}: connector {status['connector']['state']}")
            for connector_task in status["tasks"]:
                if connector_task["state"] != "RUNNING":
                    problems.append(f"{name} task {connector_task['id']}: {connector_task['state']}")
        if problems:
            raise RuntimeError("; ".join(problems))
        print(f"{len(connectors)} connectors healthy: {', '.join(sorted(connectors))}")

    check_connectors()
