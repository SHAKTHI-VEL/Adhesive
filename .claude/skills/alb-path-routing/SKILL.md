---
name: alb-path-routing
description: Use when exposing any UI through the single Terraform-owned ALB — adding a target group, listener rule or TargetGroupBinding, or configuring an app (Grafana, Prometheus, Alertmanager, Kibana, Airflow, Spark History, Kafka UI, OpenMetadata) to serve under a sub-path. Also use when debugging 404s, redirect loops or unhealthy targets behind the ALB.
---

# Single ALB with path-based routing

## How the pieces fit
1. **Terraform (01-infra)** owns the `aws_lb`, the `:80` listener, one `aws_lb_target_group` per UI (type `ip`), and one `aws_lb_listener_rule` per path.
2. **AWS Load Balancer Controller (02-platform)** watches `TargetGroupBinding` CRs and registers pod IPs into the Terraform target groups.
3. **Each app** must serve natively under its prefix, because **an ALB cannot rewrite or strip paths**. `/grafana/api/health` reaches Grafana as `/grafana/api/health`.

Why not an Ingress? It would make the controller create the ALB. The DNS name would then only be known after apply (and base URLs need it), and `terraform destroy` would orphan the ALB and block VPC deletion.

## Routing table (single source of truth; keep plan.md section 5 in sync)
| Prio | Paths | Service:port (ns) | Health check | App config |
|---|---|---|---|---|
| 10 | `/grafana`, `/grafana/*` | grafana:3000 (monitoring) | `/grafana/api/health` | `grafana.ini.server.root_url: "http://<alb>/grafana/"`, `serve_from_sub_path: true` |
| 20 | `/prometheus`, `/prometheus/*` | prometheus:9090 | `/prometheus/-/ready` | `prometheus.prometheusSpec.routePrefix: /prometheus`, `externalUrl: http://<alb>/prometheus` |
| 30 | `/alertmanager`, `/alertmanager/*` | alertmanager:9093 | `/alertmanager/-/ready` | `alertmanager.alertmanagerSpec.routePrefix: /alertmanager`, `externalUrl` |
| 40 | `/kibana`, `/kibana/*` | kibana-kb-http:5601 (logging) | `/kibana/api/status` | Kibana `config`: `server.basePath: /kibana`, `server.rewriteBasePath: true`, `server.publicBaseUrl: http://<alb>/kibana` |
| 50 | `/airflow`, `/airflow/*` | airflow-api-server:8080 (airflow) | `/airflow/api/v2/monitor/health` | Airflow 3: `AIRFLOW__API__BASE_URL=http://<alb>/airflow` (verify the key for the pinned version; Airflow 2 used `[webserver] base_url`) |
| 60 | `/spark-history`, `/spark-history/*` | spark-history:18080 (spark) | `/spark-history/` (matcher 200-399) | `SPARK_HISTORY_OPTS=-Dspark.ui.proxyBase=/spark-history`. Verify the history server serves under the prefix; if it doesn't, front it with a tiny nginx sidecar that strips the prefix |
| 70 | `/kafka-ui`, `/kafka-ui/*` | kafka-ui:8080 (streaming) | `/kafka-ui/actuator/health` | env `SERVER_SERVLET_CONTEXT_PATH=/kafka-ui` |
| default | everything else | openmetadata:8585 (catalog) | `/` on 8585, or `/healthcheck` on admin port 8586 if the TG uses `port = 8586` for health | none (OpenMetadata takes `/` because sub-path support is unreliable) |

`<alb>` comes from `data.terraform_remote_state.infra.outputs.alb_dns_name`. Template it into Helm values with `templatefile()` or `set {}`; never hard-code it.

## General fallback for apps that won't serve under a sub-path
Add an **nginx sidecar** to the pod: listen on 8081, `location /x/ { proxy_pass http://127.0.0.1:<app>/; }`, rewrite `Location` headers with `proxy_redirect`, and point the TargetGroupBinding at port 8081. Use this only after checking the app's own base-path option. OpenMetadata keeps the default route instead.

## TargetGroupBinding template
```yaml
apiVersion: elbv2.k8s.aws/v1beta1
kind: TargetGroupBinding
metadata:
  name: grafana
  namespace: monitoring
spec:
  serviceRef:
    name: kube-prometheus-stack-grafana   # check the actual Service name the chart creates
    port: 80                              # Service port, not container port
  targetGroupARN: ${tg_arns["grafana"]}
  targetType: ip
```
- Deploy these with `kubernetes_manifest` (or the kubectl provider) in the same stage as the app, with `depends_on` on the Helm release.
- The TG `port` in Terraform is informational for `ip` targets; the controller registers the pod's container port that backs the Service port. Make sure the ALB→pod SG rule covers that container port.

## Debug checklist
1. `kubectl get targetgroupbinding -A` should show no errors. Check `kubectl -n kube-system logs deploy/aws-load-balancer-controller`.
2. `aws elbv2 describe-target-health --target-group-arn ...` → if a target is unhealthy, `curl` the health path from a debug pod against `podIP:port`, including the prefix.
3. Redirect loop or blank page: the app's base URL doesn't match the ALB path, or a trailing slash is missing. Grafana needs the trailing `/` in `root_url`.
4. 404 for static assets: the app isn't actually serving under the prefix, so use the nginx sidecar fallback.
5. 403 or a timeout from your browser: the ALB SG `allowed_cidrs` doesn't include your current public IP. Update the variable and re-apply 01.
