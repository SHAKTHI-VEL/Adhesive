locals {
  # OpenMetadata 2.0 needs Elasticsearch 9.x (9.3.0 recommended) and the shared ES serves it too.
  elastic_stack_version = "9.3.0"
}

resource "kubectl_manifest" "elasticsearch" {
  yaml_body = templatefile("${path.module}/../../k8s/manifests/elasticsearch.yaml", {
    es_version = local.elastic_stack_version
  })

  # Fluent Bit and the exporter read the elastic user secret that ECK creates once the cluster forms.
  wait_for {
    field {
      key   = "status.phase"
      value = "Ready"
    }
  }

  depends_on = [helm_release.operator["eck-operator"], kubernetes_namespace_v1.workload]
}

resource "kubectl_manifest" "kibana" {
  yaml_body = templatefile("${path.module}/../../k8s/manifests/kibana.yaml", {
    es_version = local.elastic_stack_version
    alb        = local.alb_dns
  })

  depends_on = [kubectl_manifest.elasticsearch]
}

data "kubectl_file_documents" "logging_bootstrap" {
  content = file("${path.module}/../../k8s/manifests/logging-bootstrap.yaml.tftpl")
}

resource "kubectl_manifest" "logging_bootstrap" {
  for_each  = data.kubectl_file_documents.logging_bootstrap.manifests
  yaml_body = each.value

  # The Job controller adds labels to the live Job, so the provider keeps planning a re-apply that the
  # API rejects (pod templates are immutable). Terraform warns this ignore is redundant, but it is what
  # suppresses the phantom diff.
  lifecycle {
    ignore_changes = [uid]
  }

  depends_on = [kubectl_manifest.kibana]
}

resource "helm_release" "fluent_bit" {
  name      = "fluent-bit"
  namespace = "logging"
  chart     = "${path.module}/../../charts/fluent-bit-0.58.3.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [file("${path.module}/../../k8s/values/fluent-bit.yaml")]

  depends_on = [kubectl_manifest.elasticsearch, helm_release.kube_prometheus_stack]
}

resource "helm_release" "elasticsearch_exporter" {
  name      = "elasticsearch-exporter"
  namespace = "logging"
  chart     = "${path.module}/../../charts/prometheus-elasticsearch-exporter-7.4.0.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [file("${path.module}/../../k8s/values/elasticsearch-exporter.yaml")]

  depends_on = [kubectl_manifest.elasticsearch, helm_release.kube_prometheus_stack]
}

resource "kubectl_manifest" "kibana_saved_searches" {
  # The Job waits for Kibana and the data view itself, so it needs no Terraform ordering.
  yaml_body = file("${path.module}/../../k8s/manifests/kibana-saved-searches.yaml")

  depends_on = [kubernetes_namespace_v1.workload]
}
