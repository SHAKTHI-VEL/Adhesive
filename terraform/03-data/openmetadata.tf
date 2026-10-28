# The ECK credentials and CA live in the logging namespace; copy them into catalog.
data "kubernetes_secret_v1" "es_elastic_user" {
  metadata {
    name      = "logs-es-elastic-user"
    namespace = "logging"
  }
}

data "kubernetes_secret_v1" "es_http_certs" {
  metadata {
    name      = "logs-es-http-certs-public"
    namespace = "logging"
  }
}

resource "random_password" "om_truststore" {
  length  = 24
  special = false
}

resource "kubernetes_secret_v1" "openmetadata_es" {
  metadata {
    name      = "openmetadata-es"
    namespace = "catalog"
  }

  data = {
    password = data.kubernetes_secret_v1.es_elastic_user.data["elastic"]
  }
}

resource "kubernetes_secret_v1" "openmetadata_es_ca" {
  metadata {
    name      = "openmetadata-es-ca"
    namespace = "catalog"
  }

  data = {
    "ca.crt" = data.kubernetes_secret_v1.es_http_certs.data["ca.crt"]
  }
}

resource "kubernetes_secret_v1" "om_truststore" {
  metadata {
    name      = "elasticsearch-truststore-secrets"
    namespace = "catalog"
  }

  data = {
    "openmetadata-elasticsearch-truststore-password" = random_password.om_truststore.result
  }
}

resource "kubectl_manifest" "openmetadata_db" {
  yaml_body  = file("${local.manifest_dir}/openmetadata-db.yaml")
  depends_on = [kubectl_manifest.platform_db]
}

resource "helm_release" "openmetadata" {
  name      = "openmetadata"
  namespace = "catalog"
  chart     = "${path.module}/../../charts/openmetadata-2.0.5.tgz"

  atomic          = true
  wait            = true
  timeout         = 1200
  cleanup_on_fail = true

  values = [file("${path.module}/../../k8s/values/openmetadata.yaml")]

  depends_on = [
    kubectl_manifest.openmetadata_db,
    kubernetes_secret_v1.openmetadata_es,
    kubernetes_secret_v1.openmetadata_es_ca,
    kubernetes_secret_v1.om_truststore,
  ]
}

resource "kubectl_manifest" "openmetadata_tgb" {
  yaml_body = templatefile("${local.manifest_dir}/target-group-binding.yaml.tftpl", {
    name             = "openmetadata"
    namespace        = "catalog"
    service          = "openmetadata"
    port             = 8585
    target_group_arn = local.infra.target_group_arns["openmetadata"]
  })

  depends_on = [helm_release.openmetadata]
}

# The chart reads this key even with the pipeline client disabled, so it only needs to exist.
resource "kubernetes_secret_v1" "om_pipeline_client_placeholder" {
  metadata {
    name      = "airflow-secrets"
    namespace = "catalog"
  }

  data = {
    "openmetadata-airflow-password" = "unused-pipeline-client-disabled"
  }
}
