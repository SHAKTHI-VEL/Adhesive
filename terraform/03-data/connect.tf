# ECR tokens last 12 hours. Re-apply this stage to refresh the push secret before a rebuild.
data "aws_ecr_authorization_token" "this" {}

resource "kubernetes_secret_v1" "ecr_push" {
  metadata {
    name      = "ecr-push"
    namespace = "streaming"
  }

  type = "kubernetes.io/dockerconfigjson"

  data = {
    ".dockerconfigjson" = jsonencode({
      auths = {
        (data.aws_ecr_authorization_token.this.proxy_endpoint) = {
          auth = data.aws_ecr_authorization_token.this.authorization_token
        }
      }
    })
  }
}

data "kubectl_file_documents" "kafka_connect" {
  content = templatefile("${local.manifest_dir}/streaming/kafka-connect.yaml.tftpl", {
    ecr_repository = local.infra.ecr_urls["kafka-connect"]
  })
}

resource "kubectl_manifest" "kafka_connect" {
  for_each  = data.kubectl_file_documents.kafka_connect.manifests
  yaml_body = each.value

  # The KafkaConnect resource is Ready only after the image build succeeds, which can take minutes.
  wait_for_rollout = false

  depends_on = [kubectl_manifest.kafka, kubernetes_secret_v1.ecr_push, kubectl_manifest.data_scrapes]
}

data "kubectl_file_documents" "data_scrapes" {
  content = file("${local.manifest_dir}/monitoring/data-scrapes.yaml")
}

resource "kubectl_manifest" "data_scrapes" {
  for_each  = data.kubectl_file_documents.data_scrapes.manifests
  yaml_body = each.value
}

data "kubectl_file_documents" "connectors" {
  content = file("${local.manifest_dir}/streaming/connectors.yaml")
}

resource "kubectl_manifest" "connectors" {
  for_each  = data.kubectl_file_documents.connectors.manifests
  yaml_body = each.value

  depends_on = [kubectl_manifest.kafka_connect, kubectl_manifest.snowflake_secrets]
}
