"""Incrementally copy tables from MySQL or Postgres into Iceberg bronze tables.

Usage: jdbc_to_iceberg.py --source mysql|pg --tables a,b,c [--watermark-col updated_at]

Each table keeps a high-water mark in lake.bronze._watermarks, so a run only reads rows changed
since the previous one, then upserts them by id.
"""
import argparse
import os
import sys
from datetime import datetime

from pyspark.sql import SparkSession
from pyspark.sql import functions as F

CATALOG = "lake"
BRONZE = f"{CATALOG}.bronze"
WATERMARKS = f"{BRONZE}._watermarks"
EPOCH = "1970-01-01 00:00:00"
JDBC_PARTITIONS = 4


def connection(source):
    if source == "mysql":
        host, port, db = os.environ["MYSQL_HOST"], 3306, os.environ["MYSQL_DATABASE"]
        return {
            "url": f"jdbc:mysql://{host}:{port}/{db}?connectionTimeZone=UTC&forceConnectionTimeZoneToSession=true",
            "driver": "com.mysql.cj.jdbc.Driver",
            "user": os.environ["MYSQL_USER"],
            "password": os.environ["MYSQL_PASSWORD"],
        }
    host, port, db = os.environ["PG_HOST"], 5432, os.environ["PG_DATABASE"]
    return {
        "url": f"jdbc:postgresql://{host}:{port}/{db}",
        "driver": "org.postgresql.Driver",
        "user": os.environ["PG_USER"],
        "password": os.environ["PG_PASSWORD"],
    }


def read_watermark(spark, source, table):
    rows = spark.sql(
        f"SELECT wm FROM {WATERMARKS} WHERE source = '{source}' AND table_name = '{table}'"
    ).collect()
    return rows[0]["wm"].strftime("%Y-%m-%d %H:%M:%S.%f") if rows else EPOCH


def write_watermark(spark, source, table, value):
    spark.createDataFrame([(source, table, value)], "source string, table_name string, wm timestamp") \
        .createOrReplaceTempView("wm_update")
    spark.sql(f"""
        MERGE INTO {WATERMARKS} t USING wm_update u
        ON t.source = u.source AND t.table_name = u.table_name
        WHEN MATCHED THEN UPDATE SET t.wm = u.wm
        WHEN NOT MATCHED THEN INSERT *
    """)


def copy_table(spark, source, table, watermark_col, jdbc):
    watermark = read_watermark(spark, source, table)
    where = f"{watermark_col} > '{watermark}'"
    print(f"{source}.{table}: reading rows with {where}", flush=True)

    bounds = spark.read.format("jdbc").options(**jdbc) \
        .option("query", f"SELECT MIN(id) AS lo, MAX(id) AS hi, COUNT(*) AS n FROM {table} WHERE {where}") \
        .load().collect()[0]
    if not bounds["n"]:
        print(f"{source}.{table}: no new rows", flush=True)
        return 0

    # A subquery in dbtable is the only way to combine a filter with partitioned reads.
    df = spark.read.format("jdbc").options(**jdbc) \
        .option("dbtable", f"(SELECT * FROM {table} WHERE {where}) AS src") \
        .option("partitionColumn", "id") \
        .option("lowerBound", str(bounds["lo"])) \
        .option("upperBound", str(bounds["hi"] + 1)) \
        .option("numPartitions", str(JDBC_PARTITIONS)) \
        .load()

    target = f"{BRONZE}.{source}_{table}"
    if spark.catalog.tableExists(target):
        df.createOrReplaceTempView("updates")
        spark.sql(f"""
            MERGE INTO {target} t USING updates u ON t.id = u.id
            WHEN MATCHED THEN UPDATE SET *
            WHEN NOT MATCHED THEN INSERT *
        """)
    else:
        df.writeTo(target).using("iceberg").create()

    new_watermark = spark.table(target).agg(F.max(watermark_col)).collect()[0][0]
    write_watermark(spark, source, table, new_watermark)
    print(f"{source}.{table}: upserted {bounds['n']} rows, watermark now {new_watermark}", flush=True)
    return bounds["n"]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", choices=["mysql", "pg"], required=True)
    parser.add_argument("--tables", required=True)
    parser.add_argument("--watermark-col", default="updated_at")
    args = parser.parse_args()

    spark = SparkSession.builder.appName(f"jdbc-to-iceberg-{args.source}") \
        .config("spark.sql.session.timeZone", "UTC").getOrCreate()
    spark.sql(f"CREATE NAMESPACE IF NOT EXISTS {BRONZE}")
    spark.sql(f"CREATE TABLE IF NOT EXISTS {WATERMARKS} (source string, table_name string, wm timestamp) USING iceberg")

    jdbc = connection(args.source)
    total = 0
    for table in args.tables.split(","):
        total += copy_table(spark, args.source, table.strip(), args.watermark_col, jdbc)
    print(f"done at {datetime.utcnow().isoformat()}Z: {total} rows", flush=True)
    spark.stop()


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"FAILED: {error}", file=sys.stderr, flush=True)
        raise
