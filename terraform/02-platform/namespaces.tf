# Namespaces that stages 03 and the operators below expect to already exist.
# Strimzi and the Spark operator create RBAC in these at install time.
resource "kubernetes_namespace_v1" "workload" {
  for_each = toset(["monitoring", "logging", "sources", "platform-db", "streaming", "spark", "catalog", "airflow"])

  metadata {
    name = each.key
  }
}
