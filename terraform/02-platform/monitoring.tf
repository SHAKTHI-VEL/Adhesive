locals {
  alb_dns = local.infra.alb_dns_name
}

resource "kubectl_manifest" "grafana_admin_secret" {
  yaml_body = file("${path.module}/../../k8s/manifests/grafana-admin-externalsecret.yaml")

  depends_on = [kubectl_manifest.cluster_secret_store, kubernetes_namespace_v1.workload]
}

resource "helm_release" "kube_prometheus_stack" {
  name      = "kube-prometheus-stack"
  namespace = "monitoring"
  chart     = "${path.module}/../../charts/kube-prometheus-stack-92.10.1.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [templatefile("${path.module}/../../k8s/values/kube-prometheus-stack.yaml", {
    alb = local.alb_dns
  })]

  depends_on = [
    helm_release.aws_load_balancer_controller,
    kubectl_manifest.nodepools,
    kubectl_manifest.grafana_admin_secret,
    kubernetes_storage_class_v1.gp3,
  ]
}

data "kubectl_file_documents" "platform_podmonitors" {
  content = file("${path.module}/../../k8s/manifests/platform-podmonitors.yaml")
}

resource "kubectl_manifest" "platform_podmonitors" {
  for_each  = data.kubectl_file_documents.platform_podmonitors.manifests
  yaml_body = each.value

  depends_on = [helm_release.kube_prometheus_stack]
}

resource "kubectl_manifest" "target_group_binding" {
  for_each = {
    grafana = {
      namespace = "monitoring"
      service   = "kps-grafana"
      port      = 80
    }
    prometheus = {
      namespace = "monitoring"
      service   = "kps-prometheus"
      port      = 9090
    }
    alertmanager = {
      namespace = "monitoring"
      service   = "kps-alertmanager"
      port      = 9093
    }
    kibana = {
      namespace = "logging"
      service   = "kibana-kb-http"
      port      = 5601
    }
  }

  yaml_body = templatefile("${path.module}/../../k8s/manifests/target-group-binding.yaml.tftpl", {
    name             = each.key
    namespace        = each.value.namespace
    service          = each.value.service
    port             = each.value.port
    target_group_arn = local.infra.target_group_arns[each.key]
  })

  depends_on = [helm_release.kube_prometheus_stack, kubectl_manifest.kibana]
}

resource "kubernetes_config_map_v1" "grafana_dashboards" {
  for_each = fileset("${path.module}/../../k8s/dashboards", "*.json")

  metadata {
    name      = "dashboard-${trimsuffix(each.value, ".json")}"
    namespace = "monitoring"
    labels    = { grafana_dashboard = "1" }
  }

  data = {
    (each.value) = file("${path.module}/../../k8s/dashboards/${each.value}")
  }

  depends_on = [kubernetes_namespace_v1.workload]
}

resource "kubectl_manifest" "glue_poc_alerts" {
  yaml_body = file("${path.module}/../../k8s/manifests/monitoring/glue-poc-alerts.yaml")

  depends_on = [helm_release.kube_prometheus_stack]
}
