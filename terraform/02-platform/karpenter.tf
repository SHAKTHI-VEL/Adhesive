resource "helm_release" "karpenter" {
  name      = "karpenter"
  namespace = "kube-system"
  chart     = "${path.module}/../../charts/karpenter-1.15.0.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [templatefile("${path.module}/../../k8s/values/karpenter.yaml", {
    cluster_name       = local.cluster_name
    interruption_queue = local.infra.karpenter_queue_name
  })]

  depends_on = [helm_release.aws_load_balancer_controller]
}

data "kubectl_file_documents" "nodepools" {
  content = templatefile("${path.module}/../../k8s/manifests/karpenter-nodepools.yaml.tftpl", {
    cluster_name   = local.cluster_name
    node_role_name = local.infra.karpenter_node_role_name
    owner          = var.owner
  })
}

resource "kubectl_manifest" "nodepools" {
  for_each  = data.kubectl_file_documents.nodepools.manifests
  yaml_body = each.value

  depends_on = [helm_release.karpenter]
}
