output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  value = module.eks.cluster_certificate_authority_data
}

output "oidc_provider_arn" {
  value = module.eks.oidc_provider_arn
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnet_ids" {
  value = module.vpc.private_subnets
}

output "node_security_group_id" {
  value = module.eks.node_security_group_id
}

output "karpenter_node_role_name" {
  value = module.karpenter.node_iam_role_name
}

output "karpenter_queue_name" {
  value = module.karpenter.queue_name
}

output "alb_dns_name" {
  value = aws_lb.main.dns_name
}

output "target_group_arns" {
  value = { for name, tg in aws_lb_target_group.app : name => tg.arn }
}

output "ecr_urls" {
  value = { for name, repo in aws_ecr_repository.image : name => repo.repository_url }
}

output "bucket_names" {
  value = { for name, bucket in aws_s3_bucket.data : name => bucket.id }
}

output "pod_identity_bindings" {
  description = "Namespace and service account each IAM role is bound to; workloads must use exactly these."
  value       = local.pod_identities
}
