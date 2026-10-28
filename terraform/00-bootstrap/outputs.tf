output "state_bucket" {
  value       = aws_s3_bucket.state.id
  description = "Bucket name for the S3 backend in stages 01-04."
}
