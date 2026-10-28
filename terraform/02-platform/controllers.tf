resource "helm_release" "aws_load_balancer_controller" {
  name      = "aws-load-balancer-controller"
  namespace = "kube-system"
  chart     = "${path.module}/../../charts/aws-load-balancer-controller-3.6.0.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [templatefile("${path.module}/../../k8s/values/aws-load-balancer-controller.yaml", {
    cluster_name = local.cluster_name
    region       = var.region
    vpc_id       = local.infra.vpc_id
  })]
}

resource "helm_release" "external_secrets" {
  name             = "external-secrets"
  namespace        = "external-secrets"
  create_namespace = true
  chart            = "${path.module}/../../charts/external-secrets-2.13.0.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [file("${path.module}/../../k8s/values/external-secrets.yaml")]

  # The LBC webhook mutates every Service; installing before it has endpoints fails on a cold cluster.
  depends_on = [helm_release.aws_load_balancer_controller]
}

resource "kubectl_manifest" "cluster_secret_store" {
  yaml_body = file("${path.module}/../../k8s/manifests/cluster-secret-store.yaml")

  depends_on = [helm_release.external_secrets]
}
