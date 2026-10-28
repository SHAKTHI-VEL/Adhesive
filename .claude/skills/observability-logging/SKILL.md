---
name: observability-logging
description: Use when setting up or changing monitoring and logging for the Glue OSS POC — kube-prometheus-stack (Prometheus, Grafana, Alertmanager), ServiceMonitors/PodMonitors and exporters for Spark, Airflow, Kafka, CNPG, MySQL, Karpenter, plus the EFK logging pipeline (Fluent Bit → Elasticsearch via ECK → Kibana), dashboards, alerts and Kibana saved searches.
---

# Monitoring and logging

## Metrics: kube-prometheus-stack
Key values:
```yaml
prometheus:
  prometheusSpec:
    routePrefix: /prometheus
    externalUrl: http://${alb}/prometheus
    retention: 2d
    serviceMonitorSelectorNilUsesHelmValues: false
    podMonitorSelectorNilUsesHelmValues: false
    ruleSelectorNilUsesHelmValues: false
    probeSelectorNilUsesHelmValues: false
    resources: { requests: { cpu: 300m, memory: 2Gi } }
    storageSpec:
      volumeClaimTemplate:
        spec: { storageClassName: gp3, resources: { requests: { storage: 10Gi } } }
alertmanager:
  alertmanagerSpec: { routePrefix: /alertmanager, externalUrl: http://${alb}/alertmanager }
grafana:
  admin: { existingSecret: grafana-admin, userKey: admin-user, passwordKey: admin-password }
  grafana.ini:
    server: { root_url: "http://${alb}/grafana/", serve_from_sub_path: true }
  sidecar:
    dashboards: { enabled: true, label: grafana_dashboard, labelValue: "1", searchNamespace: ALL }
    datasources: { enabled: true }
  additionalDataSources:
    - name: Elasticsearch-logs   # optional: logs panels in Grafana
      type: elasticsearch
      url: https://logs-es-http.logging:9200
      # basic auth from the ECK elastic user via envFromSecret; jsonData.index "logs-k8s-*", timeField "@timestamp"
```
Disable the scrapers for components EKS manages: `kubeControllerManager`, `kubeScheduler`, `kubeEtcd`, and `kubeProxy`. They aren't reachable on EKS.

## Scrape targets (one ServiceMonitor/PodMonitor each)
| Component | How metrics are exposed |
|---|---|
| Karpenter | chart `serviceMonitor.enabled: true` (port 8080 `/metrics`) |
| AWS LB Controller | chart `serviceMonitor.enabled: true` |
| External Secrets | chart `serviceMonitor.enabled: true` |
| Spark Operator | chart `prometheus.metrics.enable` plus a podMonitor/serviceMonitor |
| Spark apps | `spark.ui.prometheus.enabled=true` plus the `PrometheusServlet` sink in `metrics.properties` (`*.sink.prometheusServlet.class=org.apache.spark.metrics.sink.PrometheusServlet`, path `/metrics/prometheus`); a PodMonitor selecting `spark-role in (driver)` on port 4040, paths `/metrics/prometheus` and `/metrics/executors/prometheus` |
| Airflow | chart `statsd.enabled: true`; a ServiceMonitor on the statsd service port `9102`. Map Airflow statsd names with the chart's default mapping |
| CNPG (both clusters) | `spec.monitoring.enablePodMonitor: true` |
| MySQL | `prom/mysqld-exporter` sidecar (exporter user via `.my.cnf` from a Secret), ServiceMonitor port 9104 |
| Kafka | Strimzi `kafkaExporter: {}` plus the JMX Prometheus exporter `metricsConfig` (use Strimzi's example ConfigMaps) and PodMonitors from the Strimzi examples |
| Kafka Connect | `metricsConfig` JMX exporter, PodMonitor |
| Elasticsearch | `prometheus-elasticsearch-exporter` chart pointing at ECK (https, elastic user) |
| Fluent Bit | `HTTP_Server On`, port 2020, `/api/v2/metrics/prometheus`, ServiceMonitor |
| Hive Metastore / Spark History | optional; skip unless cheap |

## Logging: EFK
**Elasticsearch (ECK):**
```yaml
apiVersion: elasticsearch.k8s.elastic.co/v1
kind: Elasticsearch
metadata: { name: logs, namespace: logging }
spec:
  version: <pin>
  nodeSets:
    - name: default
      count: 1
      config: { node.store.allow_mmap: false }
      podTemplate:
        metadata: { annotations: { karpenter.sh/do-not-disrupt: "true" } }
        spec:
          nodeSelector: { karpenter.sh/nodepool: general }
          containers:
            - name: elasticsearch
              env: [{ name: ES_JAVA_OPTS, value: "-Xms2g -Xmx2g" }]
              resources: { requests: { cpu: 500m, memory: 4Gi }, limits: { memory: 4Gi } }
      volumeClaimTemplates:
        - metadata: { name: elasticsearch-data }
          spec: { storageClassName: gp3, accessModes: [ReadWriteOnce], resources: { requests: { storage: 20Gi } } }
```
- ILM policy `logs-2d`: delete phase at 2d. Use an index template for `logs-k8s-*` with `number_of_replicas: 0`, so a single node stays green.
- Apply both through a one-shot Job using `curl` with the elastic user from secret `logs-es-elastic-user`.

**Kibana (ECK):** `elasticsearchRef: {name: logs}`, config `server.basePath: /kibana`, `server.rewriteBasePath: true`, `server.publicBaseUrl: http://${alb}/kibana`. Disable the self-signed TLS on Kibana's HTTP endpoint (`http.tls.selfSignedCertificate.disabled: true`) so the ALB can speak HTTP to it.

**Fluent Bit** (official `fluent/fluent-bit` chart, DaemonSet):
```
[INPUT]   Name tail, Path /var/log/containers/*.log, multiline.parser docker,cri, Tag kube.*, Mem_Buf_Limit 20MB, Skip_Long_Lines On
[FILTER]  Name kubernetes, Match kube.*, Merge_Log On, Keep_Log Off, K8S-Logging.Parser On, K8S-Logging.Exclude On, Labels On, Annotations Off
[FILTER]  Name multiline, Match kube.*, multiline.key_content log, multiline.parser java,python
[FILTER]  Name grep, Match kube.*, Exclude $kubernetes['namespace_name'] logging   # avoid log feedback loops (optional)
[OUTPUT]  Name es, Match kube.*, Host logs-es-http.logging.svc, Port 9200, tls On, tls.verify Off,
          HTTP_User elastic, HTTP_Passwd ${ES_PASSWORD}, Logstash_Format On, Logstash_Prefix logs-k8s,
          Suppress_Type_Name On, Replace_Dots On, Retry_Limit 5
```
- `ES_PASSWORD` comes from an env `secretKeyRef` copied (via ESO, or by referencing the ECK secret from the `logging` namespace) into the Fluent Bit namespace.
- Toleration `operator: Exists`, so it runs on system and spark nodes too.

**Kibana bootstrap Job:** after Kibana is ready, create the data view `logs-k8s-*` (time field `@timestamp`) and three saved searches via the Kibana saved-objects API (header `kbn-xsrf: true`; remember the `/kibana` base path):
- "Spark driver errors": `kubernetes.namespace_name:spark and kubernetes.labels.spark-role:driver and log:(ERROR or Exception)`
- "Airflow task logs": `kubernetes.namespace_name:airflow`
- "Debezium connector logs": `kubernetes.namespace_name:streaming and kubernetes.labels.strimzi_io/kind:KafkaConnect`

## Dashboards (ConfigMaps labelled `grafana_dashboard: "1"`, JSON in `k8s/dashboards/`)
- Prefer community dashboards from grafana.com (Karpenter, CNPG, MySQL exporter, Strimzi Kafka/Connect, Elasticsearch exporter, Fluent Bit, Airflow statsd, Spark).
- Download the JSON at build time, set `"datasource": {"type": "prometheus", "uid": "prometheus"}`, and record the dashboard IDs and revisions in `versions.md`.
- Build one custom **"Glue POC Overview"** dashboard: pipeline DAG status, last successful batch run age, Spark apps running/failed, CDC connector task states, Kafka consumer lag for the Snowflake sink, Karpenter nodes by capacity type, and the ES ingest rate.

## Alerts (PrometheusRule `glue-poc-alerts`)
- `AirflowDagRunFailed`: increase of `airflow_dagrun_duration_failed_count` (or the equivalent statsd-mapped metric) > 0 over 10m.
- `SparkApplicationFailed`: a Spark Operator failed-apps counter increase > 0. Check the exact metric names in the operator's `/metrics`.
- `KafkaConnectTaskNotRunning`: a connector or task status metric from JMX ≠ running for 5m.
- `CNPGInstanceDown`: `cnpg_collector_up == 0` for 2m.
- `FluentBitOutputErrors`: `rate(fluentbit_output_errors_total[5m]) > 0`.
- `ElasticsearchClusterRed`: `elasticsearch_cluster_health_status{color="red"} == 1`.
- `KarpenterNodesNotReady`: nodes owned by Karpenter not Ready for 10m.

Verify every metric name against the live `/metrics` output before committing a rule. Alertmanager needs no receivers; the UI is enough for the demo.
