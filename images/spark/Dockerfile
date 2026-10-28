# Hadoop in the base image is 3.3.4, so hadoop-aws must stay on 3.3.4.
# aws-java-sdk-bundle is newer than the 1.12.262 hadoop-aws was built against because
# only recent 1.12.x releases understand the EKS Pod Identity token file.
FROM apache/spark:3.5.9-scala2.12-java17-python3-ubuntu

USER root

RUN set -eu; \
    fetch() { \
      curl -fsSL -o "/opt/spark/jars/$(basename "$1")" "https://repo1.maven.org/maven2/$1"; \
      echo "$2  /opt/spark/jars/$(basename "$1")" | sha256sum -c -; \
    }; \
    fetch com/mysql/mysql-connector-j/9.7.0/mysql-connector-j-9.7.0.jar 0353648eaa1c91e0f4020c959abf756bc866ffd583df22ae6b6f6e0cbd43eb44; \
    fetch org/postgresql/postgresql/42.7.14/postgresql-42.7.14.jar 73914527305a40cce504b0d3d90b23caf565136912d607ae8ae7c5895512332c; \
    fetch org/apache/iceberg/iceberg-spark-runtime-3.5_2.12/1.10.2/iceberg-spark-runtime-3.5_2.12-1.10.2.jar c562d482dcd16b666e808b755469fbc4b2604284b41622c9d87e2c02b7cc6c5f; \
    fetch org/apache/iceberg/iceberg-aws-bundle/1.10.2/iceberg-aws-bundle-1.10.2.jar a2395ab49bf87e971e5588db644194ac18e9c0e0b44a7ad5a422a97648a38415; \
    fetch org/apache/hadoop/hadoop-aws/3.3.4/hadoop-aws-3.3.4.jar 53f9ae03c681a30a50aa17524bd9790ab596b28481858e54efd989a826ed3a4a; \
    fetch com/amazonaws/aws-java-sdk-bundle/1.12.797/aws-java-sdk-bundle-1.12.797.jar 251115656f2b66ad644b6fc69152db5275ed26d8747fecabe59ac59bc1a4b42b; \
    fetch net/snowflake/spark-snowflake_2.12/3.2.2-spark_3.5/spark-snowflake_2.12-3.2.2-spark_3.5.jar 2650a0d1712eebf8bd7fce3ed1496db9a1221ebd8dd6bbc88fd9516becf3a244; \
    fetch net/snowflake/snowflake-jdbc/4.0.2/snowflake-jdbc-4.0.2.jar 8447eff0cf04cd327ab6b6f642a3a21ac2c1c2f2ce442953a11f5cf2b0fcd4bb

COPY pipelines/spark_jobs/ /opt/jobs/

USER spark
