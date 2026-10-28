# dbt, Great Expectations and the OpenMetadata ingestion CLI have conflicting pins,
# so each lives in its own virtualenv. DAG pods call the tools by absolute path.
FROM python:3.11-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends gettext-base git curl \
    && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/dbt-venv \
    && /opt/dbt-venv/bin/pip install --no-cache-dir dbt-snowflake==1.12.3

RUN python -m venv /opt/gx-venv \
    && /opt/gx-venv/bin/pip install --no-cache-dir "great_expectations[snowflake]==1.24.0"

# The ingestion package version must match the OpenMetadata server (2.0.5).
RUN python -m venv /opt/om-venv \
    && /opt/om-venv/bin/pip install --no-cache-dir "openmetadata-ingestion[mysql,postgres,snowflake,airflow]==2.0.5.0"

# The dbt lineage workflow imports this parser, but the base package does not pull it in without the heavy `dbt` extra.
RUN /opt/om-venv/bin/pip install --no-cache-dir collate-dbt-artifacts-parser==0.1.4

COPY pipelines/dbt /opt/dbt
COPY pipelines/gx /opt/gx
COPY pipelines/openmetadata /opt/om

ENV PATH="/opt/dbt-venv/bin:${PATH}" \
    DBT_PROFILES_DIR=/opt/dbt \
    DBT_PROJECT_DIR=/opt/dbt

WORKDIR /opt/dbt
