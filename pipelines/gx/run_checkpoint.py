"""Validate the RAW tables with Great Expectations (GX Core 1.x) and exit non-zero on any failure.

Credentials come from the `snowflake` secret exposed with the prefix SNOWFLAKE_.
"""
import os
import sys

# GX phones home by default; a batch job in a private cluster should not.
os.environ.setdefault("GX_ANALYTICS_ENABLED", "false")

import great_expectations as gx
import great_expectations.expectations as gxe
from great_expectations.datasource.fluent.snowflake_datasource import KeyPairConnectionDetails

SCHEMA = "RAW"


def pem_body(pem):
    """GX wants the key body without PEM header, footer or newlines."""
    return "".join(line for line in pem.strip().splitlines() if not line.startswith("-----"))


def build_context():
    env = os.environ
    context = gx.get_context(mode="ephemeral")
    datasource = context.data_sources.add_snowflake(
        name="snowflake_raw",
        connection_string=KeyPairConnectionDetails(
            account=env["SNOWFLAKE_account"],
            user=env["SNOWFLAKE_user"],
            private_key=pem_body(env["SNOWFLAKE_private_key"]),
            database=env["SNOWFLAKE_database"],
            schema=SCHEMA,
            warehouse=env["SNOWFLAKE_warehouse"],
            role=env["SNOWFLAKE_role"],
        ),
    )
    return context, datasource


def validation(context, datasource, table, expectations):
    asset = datasource.add_table_asset(name=table, table_name=table, schema_name=SCHEMA)
    batch_definition = asset.add_batch_definition_whole_table(f"{table}_whole")
    suite = context.suites.add(gx.ExpectationSuite(name=f"{table}_suite", expectations=expectations))
    return context.validation_definitions.add(
        gx.ValidationDefinition(name=f"{table}_validation", data=batch_definition, suite=suite)
    )


def main():
    context, datasource = build_context()
    definitions = [
        validation(context, datasource, "MYSQL_ORDERS", [
            gxe.ExpectTableRowCountToBeBetween(min_value=1),
            gxe.ExpectColumnValuesToNotBeNull(column="ID"),
            gxe.ExpectColumnValuesToBeUnique(column="ID"),
            gxe.ExpectColumnValuesToBeBetween(column="AMOUNT", min_value=0),
        ]),
        validation(context, datasource, "PG_PAYMENTS", [
            gxe.ExpectTableRowCountToBeBetween(min_value=1),
            gxe.ExpectColumnValuesToNotBeNull(column="ID"),
            gxe.ExpectColumnValuesToNotBeNull(column="ORDER_ID"),
            gxe.ExpectColumnValuesToBeBetween(column="AMOUNT", min_value=0),
        ]),
    ]
    checkpoint = context.checkpoints.add(gx.Checkpoint(name="raw_checkpoint", validation_definitions=definitions))
    result = checkpoint.run()

    for key, outcome in result.run_results.items():
        stats = outcome.statistics
        name = str(key).split("/")[-1]
        print(f"{name}: {stats['successful_expectations']}/{stats['evaluated_expectations']} expectations passed", flush=True)
    print(f"raw_checkpoint success={result.success}", flush=True)
    sys.exit(0 if result.success else 1)


if __name__ == "__main__":
    main()
