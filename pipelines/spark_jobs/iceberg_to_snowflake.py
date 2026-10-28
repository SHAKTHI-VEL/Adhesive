"""Copy Iceberg bronze tables into Snowflake RAW.

Usage: iceberg_to_snowflake.py --tables mysql_orders,pg_payments

A full overwrite is fine at this POC's size. Credentials come from the `snowflake` secret, which the
SparkApplication exposes with the prefix SNOWFLAKE_ (SNOWFLAKE_account, SNOWFLAKE_private_key, ...).
"""
import argparse
import os
import sys

from pyspark.sql import SparkSession

SNOWFLAKE_SOURCE = "net.snowflake.spark.snowflake"


def pem_body(pem):
    """The connector wants the PKCS8 key body without header, footer or newlines."""
    return "".join(line for line in pem.strip().splitlines() if not line.startswith("-----"))


def snowflake_options():
    env = os.environ
    return {
        "sfURL": env["SNOWFLAKE_url"],
        "sfUser": env["SNOWFLAKE_user"],
        "sfRole": env["SNOWFLAKE_role"],
        "sfWarehouse": env["SNOWFLAKE_warehouse"],
        "sfDatabase": env["SNOWFLAKE_database"],
        "sfSchema": "RAW",
        "pem_private_key": pem_body(env["SNOWFLAKE_private_key"]),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tables", required=True)
    args = parser.parse_args()

    spark = SparkSession.builder.appName("iceberg-to-snowflake") \
        .config("spark.sql.session.timeZone", "UTC").getOrCreate()
    options = snowflake_options()

    for table in args.tables.split(","):
        table = table.strip()
        df = spark.table(f"lake.bronze.{table}")
        count = df.count()
        df.write.format(SNOWFLAKE_SOURCE).options(**options) \
            .option("dbtable", table.upper()).mode("overwrite").save()
        print(f"{table}: wrote {count} rows to RAW.{table.upper()}", flush=True)

    spark.stop()


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"FAILED: {error}", file=sys.stderr, flush=True)
        raise
