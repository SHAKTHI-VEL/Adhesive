resource "kubectl_manifest" "airflow_secrets" {
  yaml_body = file("${local.manifest_dir}/airflow-secrets.yaml.tftpl")
}

resource "helm_release" "airflow" {
  name      = "airflow"
  namespace = "airflow"
  chart     = "${path.module}/../../charts/airflow-1.22.0.tgz"

  atomic          = true
  wait            = true
  timeout         = 900
  cleanup_on_fail = true

  values = [templatefile("${path.module}/../../k8s/values/airflow.yaml", {
    airflow_repository = local.infra.ecr_urls["airflow"]
    alb                = local.infra.alb_dns_name
    spark_image        = local.spark_image
    dbt_gx_image       = "${local.infra.ecr_urls["dbt-gx"]}:latest"
    lake_bucket        = local.infra.bucket_names["lake"]
    events_bucket      = local.infra.bucket_names["spark-events"]
  })]

  depends_on = [kubectl_manifest.airflow_secrets, kubectl_manifest.platform_db]
}

resource "kubectl_manifest" "airflow_tgb" {
  yaml_body = templatefile("${local.manifest_dir}/target-group-binding.yaml.tftpl", {
    name             = "airflow"
    namespace        = "airflow"
    service          = "airflow-api-server"
    port             = 8080
    target_group_arn = local.infra.target_group_arns["airflow"]
  })

  depends_on = [helm_release.airflow]
}

data "kubectl_file_documents" "airflow_rbac" {
  content = file("${local.manifest_dir}/airflow-rbac.yaml")
}

resource "kubectl_manifest" "airflow_rbac" {
  for_each  = data.kubectl_file_documents.airflow_rbac.manifests
  yaml_body = each.value
}
