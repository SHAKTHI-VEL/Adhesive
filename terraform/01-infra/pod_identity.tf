locals {
  lake_arns = [
    aws_s3_bucket.data["lake"].arn,
    "${aws_s3_bucket.data["lake"].arn}/*",
  ]
  events_arns = [
    aws_s3_bucket.data["spark-events"].arn,
    "${aws_s3_bucket.data["spark-events"].arn}/*",
  ]

  s3_full = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket", "s3:GetBucketLocation", "s3:AbortMultipartUpload", "s3:ListBucketMultipartUploads"]
  s3_read = ["s3:GetObject", "s3:ListBucket", "s3:GetBucketLocation"]

  # Namespaces and service accounts are fixed here so stages 02/03 must create
  # workloads with exactly these names.
  pod_identities = {
    lbc = {
      namespace       = "kube-system"
      service_account = "aws-load-balancer-controller"
    }
    ebs_csi = {
      namespace       = "kube-system"
      service_account = "ebs-csi-controller-sa"
    }
    eso = {
      namespace       = "external-secrets"
      service_account = "external-secrets"
    }
    spark = {
      namespace       = "spark"
      service_account = "spark"
    }
    spark_history = {
      namespace       = "spark"
      service_account = "spark-history"
    }
    airflow_worker = {
      namespace       = "airflow"
      service_account = "airflow-worker"
    }
    hive_metastore = {
      namespace       = "catalog"
      service_account = "hive-metastore"
    }
  }
}

module "pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "2.9.0"

  for_each = local.pod_identities

  name            = "gop-${replace(each.key, "_", "-")}"
  use_name_prefix = false

  attach_aws_lb_controller_policy = each.key == "lbc"
  attach_aws_ebs_csi_policy       = each.key == "ebs_csi"

  # policy_statements below are ignored unless this is set.
  attach_custom_policy = contains(["spark", "spark_history", "airflow_worker", "hive_metastore"], each.key)

  attach_external_secrets_policy        = each.key == "eso"
  external_secrets_secrets_manager_arns = each.key == "eso" ? ["arn:aws:secretsmanager:${var.region}:${local.account_id}:secret:glue-oss-poc/*"] : []

  policy_statements = lookup({
    spark = [
      { sid = "Lake", actions = local.s3_full, resources = local.lake_arns },
      { sid = "Events", actions = local.s3_full, resources = local.events_arns },
    ]
    spark_history = [
      { sid = "EventsRead", actions = local.s3_read, resources = local.events_arns },
    ]
    airflow_worker = [
      { sid = "LakeRead", actions = local.s3_read, resources = local.lake_arns },
    ]
    hive_metastore = [
      { sid = "Lake", actions = local.s3_full, resources = local.lake_arns },
    ]
  }, each.key, [])

  # The EBS CSI association is created by the EKS addon itself; a second one conflicts (409).
  associations = each.key == "ebs_csi" ? {} : {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = each.value.namespace
      service_account = each.value.service_account
    }
  }
}
