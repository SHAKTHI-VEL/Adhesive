"""Smoke-test job: estimates pi so scripts/smoke-test.sh can prove SparkApplications run end to end."""
import random
from operator import add

from pyspark.sql import SparkSession

SAMPLES = 2_000_000
PARTITIONS = 4


def inside_unit_circle(_):
    x, y = random.random(), random.random()
    return 1 if x * x + y * y <= 1 else 0


if __name__ == "__main__":
    spark = SparkSession.builder.appName("spark-pi").getOrCreate()
    hits = spark.sparkContext.parallelize(range(SAMPLES), PARTITIONS).map(inside_unit_circle).reduce(add)
    print(f"pi is roughly {4.0 * hits / SAMPLES}")
    spark.stop()
