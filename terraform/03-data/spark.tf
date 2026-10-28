locals {
  spark_image = "${local.infra.ecr_urls["spark"]}:latest"
}

data "kubectl_file_documents" "spark_history" {
  content = templatefile("${local.manifest_dir}/spark/spark-history.yaml.tftpl", {
    spark_image   = local.spark_image
    events_bucket = local.infra.bucket_names["spark-events"]
    region        = var.region
  })
}

resource "kubectl_manifest" "spark_history" {
  for_each  = data.kubectl_file_documents.spark_history.manifests
  yaml_body = each.value
}

resource "kubectl_manifest" "spark_history_tgb" {
  yaml_body = templatefile("${local.manifest_dir}/target-group-binding.yaml.tftpl", {
    name             = "spark-history"
    namespace        = "spark"
    service          = "spark-history"
    port             = 18080
    target_group_arn = local.infra.target_group_arns["spark-history"]
  })

  depends_on = [kubectl_manifest.spark_history]
}

data "kubectl_file_documents" "spark_secrets" {
  content = file("${local.manifest_dir}/spark/spark-secrets.yaml")
}

resource "kubectl_manifest" "spark_secrets" {
  for_each  = data.kubectl_file_documents.spark_secrets.manifests
  yaml_body = each.value
}
