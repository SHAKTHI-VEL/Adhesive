locals {
  manifest_dir = "${path.module}/../../k8s/manifests"
}

data "kubectl_file_documents" "mysql" {
  content = file("${local.manifest_dir}/sources/mysql.yaml")
}

data "kubectl_file_documents" "pg_source" {
  content = file("${local.manifest_dir}/sources/pg-source.yaml")
}

data "kubectl_file_documents" "platform_db" {
  content = file("${local.manifest_dir}/platform-db/platform-db.yaml")
}

resource "kubectl_manifest" "mysql" {
  for_each  = data.kubectl_file_documents.mysql.manifests
  yaml_body = each.value
}

resource "kubectl_manifest" "pg_source" {
  for_each  = data.kubectl_file_documents.pg_source.manifests
  yaml_body = each.value
}

resource "kubectl_manifest" "platform_db" {
  for_each  = data.kubectl_file_documents.platform_db.manifests
  yaml_body = each.value
}

resource "kubernetes_config_map_v1" "data_scripts" {
  metadata {
    name      = "data-scripts"
    namespace = "sources"
  }

  data = {
    "seed.py"      = file("${path.module}/../../pipelines/seed/seed.py")
    "generator.py" = file("${path.module}/../../pipelines/seed/generator.py")
  }
}

resource "kubectl_manifest" "data_generator" {
  yaml_body  = file("${local.manifest_dir}/sources/data-generator.yaml")
  depends_on = [kubernetes_config_map_v1.data_scripts, kubectl_manifest.mysql, kubectl_manifest.pg_source]
}

data "kubectl_file_documents" "hive_metastore" {
  content = templatefile("${local.manifest_dir}/catalog/hive-metastore.yaml.tftpl", {
    lake_bucket     = local.infra.bucket_names["lake"]
    region          = var.region
    config_checksum = filemd5("${local.manifest_dir}/catalog/hive-metastore.yaml.tftpl")
  })
}

resource "kubectl_manifest" "hive_metastore" {
  for_each  = data.kubectl_file_documents.hive_metastore.manifests
  yaml_body = each.value

  wait_for_rollout = false

  depends_on = [kubectl_manifest.platform_db]
}

data "kubectl_file_documents" "kafka" {
  content = file("${local.manifest_dir}/streaming/kafka.yaml")
}

resource "kubectl_manifest" "kafka" {
  for_each  = data.kubectl_file_documents.kafka.manifests
  yaml_body = each.value
}

resource "kubectl_manifest" "kafka_ui" {
  for_each  = data.kubectl_file_documents.kafka_ui.manifests
  yaml_body = each.value

  depends_on = [kubectl_manifest.kafka]
}

data "kubectl_file_documents" "kafka_ui" {
  content = file("${local.manifest_dir}/streaming/kafka-ui.yaml")
}

resource "kubectl_manifest" "kafka_ui_tgb" {
  yaml_body = templatefile("${local.manifest_dir}/target-group-binding.yaml.tftpl", {
    name             = "kafka-ui"
    namespace        = "streaming"
    service          = "kafka-ui"
    port             = 8080
    target_group_arn = local.infra.target_group_arns["kafka-ui"]
  })

  depends_on = [kubectl_manifest.kafka_ui]
}

data "kubectl_file_documents" "snowflake_secrets" {
  content = file("${local.manifest_dir}/snowflake-externalsecrets.yaml")
}

resource "kubectl_manifest" "snowflake_secrets" {
  for_each  = data.kubectl_file_documents.snowflake_secrets.manifests
  yaml_body = each.value
}
