locals {
  buckets = toset(["lake", "spark-events"])
  repos   = toset(["spark", "airflow", "dbt-gx", "kafka-connect"])
}

resource "aws_s3_bucket" "data" {
  for_each = local.buckets

  bucket        = "gop-${each.key}-${local.account_id}"
  force_destroy = true
}

# The Spark History Server refuses to start unless its log directory exists, and S3 has no empty
# directories, so a fresh bucket needs a marker object under the prefix Spark writes event logs to.
resource "aws_s3_object" "spark_events_prefix" {
  bucket  = aws_s3_bucket.data["spark-events"].id
  key     = "events/"
  content = ""
}

resource "aws_s3_bucket_public_access_block" "data" {
  for_each = local.buckets

  bucket                  = aws_s3_bucket.data[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "data" {
  for_each = local.buckets

  bucket = aws_s3_bucket.data[each.key].id

  rule {
    id     = "expire-after-7-days"
    status = "Enabled"

    filter {}

    expiration {
      days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_ecr_repository" "image" {
  for_each = local.repos

  name         = "gop-${each.key}"
  force_delete = true
}

resource "aws_ecr_lifecycle_policy" "image" {
  for_each = local.repos

  repository = aws_ecr_repository.image[each.key].name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 5 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 5
      }
      action = { type = "expire" }
    }]
  })
}
