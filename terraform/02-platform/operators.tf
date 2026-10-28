# Operators run on Karpenter's general pool, so they wait for the NodePools.
locals {
  operators = {
    cloudnative-pg = {
      namespace = "cnpg-system"
      chart     = "cloudnative-pg"
      version   = "0.29.1"
    }
    strimzi = {
      namespace = "strimzi"
      chart     = "strimzi-kafka-operator"
      version   = "1.3.0"
    }
    spark-operator = {
      namespace = "spark-operator"
      chart     = "spark-operator"
      version   = "2.5.2"
    }
    eck-operator = {
      namespace = "elastic-system"
      chart     = "eck-operator"
      version   = "3.5.0"
    }
  }
}

resource "helm_release" "operator" {
  for_each = local.operators

  name             = each.key
  namespace        = each.value.namespace
  create_namespace = true
  chart            = "${path.module}/../../charts/${each.value.chart}-${each.value.version}.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [file("${path.module}/../../k8s/values/${each.key}.yaml")]

  depends_on = [
    helm_release.aws_load_balancer_controller,
    kubectl_manifest.nodepools,
    kubernetes_namespace_v1.workload,
    kubernetes_storage_class_v1.gp3,
  ]
}
