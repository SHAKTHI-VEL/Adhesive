FROM apache/airflow:3.2.2-python3.11

# The constraints file keeps provider dependencies compatible with this Airflow release.
RUN pip install --no-cache-dir \
    --constraint "https://raw.githubusercontent.com/apache/airflow/constraints-3.2.2/constraints-3.11.txt" \
    apache-airflow-providers-cncf-kubernetes \
    apache-airflow-providers-snowflake \
    apache-airflow-providers-fab \
    apache-airflow-providers-http

# One template drives every SparkApplication, whether submitted by a DAG or by scripts/run-spark-job.sh.
COPY --chown=airflow:0 k8s/manifests/spark/sparkapp-template.yaml /opt/airflow/spark/sparkapp-template.yaml
COPY --chown=airflow:0 pipelines/dags/ /opt/airflow/dags/
