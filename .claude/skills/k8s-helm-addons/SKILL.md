---
name: k8s-helm-addons
description: Use when adding or changing any Helm release, operator, CRD instance or raw Kubernetes manifest in terraform/02-platform or terraform/03-data — Karpenter NodePools, AWS Load Balancer Controller, External Secrets, CNPG, Strimzi, Spark Operator, ECK, Airflow, OpenMetadata, Hive Metastore. Covers values-file conventions, scheduling onto Karpenter pools, resources, storage and secrets.
---

# Kubernetes / Helm conventions

## Terraform + Helm mechanics
- One `helm_release` per component. Values live in `k8s/values/<release>.yaml`, loaded with `templatefile()` so outputs (ALB DNS, TG ARNs, bucket names, ECR URLs) are injected.
- Set `atomic = true`, `wait = true`, `timeout = 900`, `cleanup_on_fail = true`, and `create_namespace = true`.
- Pin `version` to an exact chart version and record it in `versions.md`.
- CRD instances (NodePool, EC2NodeClass, Cluster, Kafka, KafkaConnect, KafkaConnector, Elasticsearch, Kibana, ExternalSecret, TargetGroupBinding):
  - `kubernetes_manifest` fails at plan time if the CRD doesn't exist yet. Either put operators in 02 and instances in 03 (preferred), or use the `alekc/kubectl` provider's `kubectl_manifest`, which tolerates missing CRDs.
  - Add `depends_on` on the operator release.
- Before writing values, run `helm show values <chart> --version <v>`; never guess keys.

## Namespaces
`karpenter`, `kube-system` (LBC), `external-secrets`, `monitoring`, `logging`, `elastic-system` (ECK operator), `cnpg-system`, `strimzi`, `spark-operator`, `sources`, `platform-db`, `streaming`, `spark`, `catalog`, `airflow`.

## Scheduling
| Workload | Where |
|---|---|
| Karpenter, LBC, ESO, CoreDNS, metrics-server | system MNG: `nodeSelector: {role: system}` + toleration `CriticalAddonsOnly` |
| Everything else | Karpenter `general` pool: `nodeSelector: {karpenter.sh/nodepool: general}` |
| Spark executors (and optionally drivers) | Karpenter `spark` pool: `nodeSelector: {workload: spark}` + toleration `workload=spark:NoSchedule` |
| Fluent Bit, node-exporter | DaemonSets tolerating all taints (`operator: Exists`) |

Stateful pods (DBs, ES, Kafka, Prometheus) on spot nodes is acceptable for a demo. Add the annotation `karpenter.sh/do-not-disrupt: "true"` on them so consolidation doesn't evict them mid-demo.

## Karpenter (v1 APIs; verify the current apiVersion)
```yaml
apiVersion: karpenter.k8s.aws/v1
kind: EC2NodeClass
metadata: { name: default }
spec:
  role: <node-role-name from 01>
  amiSelectorTerms: [{ alias: al2023@latest }]
  subnetSelectorTerms: [{ tags: { karpenter.sh/discovery: <cluster> } }]
  securityGroupSelectorTerms: [{ tags: { karpenter.sh/discovery: <cluster> } }]
  blockDeviceMappings:
    - deviceName: /dev/xvda
      ebs: { volumeSize: 50Gi, volumeType: gp3, deleteOnTermination: true }
  tags: { project: glue-oss-poc, ttl: demo }
---
apiVersion: karpenter.sh/v1
kind: NodePool
metadata: { name: general }
spec:
  template:
    spec:
      nodeClassRef: { group: karpenter.k8s.aws, kind: EC2NodeClass, name: default }
      requirements:
        - { key: karpenter.sh/capacity-type, operator: In, values: [spot, on-demand] }
        - { key: kubernetes.io/arch, operator: In, values: [amd64] }
        - { key: karpenter.k8s.aws/instance-category, operator: In, values: [c, m, r] }
        - { key: karpenter.k8s.aws/instance-generation, operator: Gt, values: ["4"] }
        - { key: karpenter.k8s.aws/instance-size, operator: In, values: [large, xlarge, 2xlarge] }
      expireAfter: 24h
  limits: { cpu: "48", memory: 192Gi }
  disruption: { consolidationPolicy: WhenEmptyOrUnderutilized, consolidateAfter: 1m }
```
The `spark` pool is the same, but with `capacity-type: [spot]`, a taint `workload=spark:NoSchedule`, a label `workload: spark`, and limits `cpu: "24"`.

## Resources
- Always set requests. Set memory limits at about 1.5× the request, with no CPU limits. Use plan.md section 8 for sizing.
- JVM apps (ES, Kafka, HMS, Spark, Kibana via Node, OpenMetadata) should set heap explicitly at about 50–60% of the memory limit.

## Storage
- `gp3` is the default StorageClass (`ebs.csi.aws.com`, `WaitForFirstConsumer`, `reclaimPolicy: Delete`, `allowVolumeExpansion: true`). Remove the default annotation from `gp2`.
- Default to 10Gi PVCs, except Elasticsearch at 20Gi.

## Secrets
- No plaintext secrets in values or manifests. Terraform writes Secrets Manager entries under `glue-oss-poc/<name>`.
- `ExternalSecret` objects (refreshInterval `1h`) create the K8s Secrets that charts reference via `existingSecret`-style keys.
- A `ClusterSecretStore` named `aws-sm` uses provider `aws`, service `SecretsManager`, region `ap-south-1`, and auth via the ESO pod's Pod Identity, so no `auth` block is needed.

## Operator-specific gotchas
- **CNPG:** create extra databases with `Database` CRs (or `postInitSQL`) and the owner roles with `managed.roles`. For the Postgres source, set `postgresql.parameters.wal_level: logical` and grant the `debezium` role REPLICATION. Enable `monitoring.enablePodMonitor: true`.
- **Strimzi:**
  - KRaft with `KafkaNodePool` (roles controller+broker, 1 replica). Set `offsets.topic.replication.factor`, `transaction.state.log.replication.factor`, and `default.replication.factor` to 1.
  - KafkaConnect `build.output` goes to ECR (`type: docker`, with a push secret from ECR auth, or use Pod Identity plus the ECR credential helper; document which).
  - The `config.providers` FileConfigProvider/KubernetesSecretConfigProvider passes Snowflake and DB creds to connectors.
- **Spark Operator (kubeflow):** set `spark.jobNamespaces: [spark]`, enable the webhook (needed for nodeSelector/tolerations/volumes), and enable metrics with a ServiceMonitor.
- **ECK:** Elasticsearch `logs` uses `nodeSets[0].count: 1` with `node.store.allow_mmap: false` (avoids a vm.max_map_count init container) and `ES_JAVA_OPTS=-Xms2g -Xmx2g`. Kibana gets `elasticsearchRef` plus the sub-path config.
- **Airflow official chart:**
  - Set `executor: KubernetesExecutor`, `postgresql.enabled: false`, and `data.metadataSecretName`.
  - Set `images.airflow` to ECR, `statsd.enabled: true`, and `createUserJob`/`migrateDatabaseJob` with `useHelmHooks: false` (avoids Helm hook timeouts in Terraform).
  - Pod template nodeSelector goes to the general pool.
- **OpenMetadata chart:** point `openmetadata.config.database` at platform-db and `openmetadata.config.elasticsearch` at ECK (https, with the user/password from the ECK `<name>-es-elastic-user` secret, and `searchIndexMappingLanguage`/index prefix `om`). Set `pipelineServiceClientConfig.enabled: false`.

## Validation before handing back
- `helm template` each release with the rendered values and pipe it to `kubectl apply --dry-run=server -f -` once the cluster exists.
- After the user approves the apply: `kubectl get pods -A | grep -v Running` should be empty apart from Completed jobs.
