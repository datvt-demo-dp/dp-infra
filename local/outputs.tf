output "vpc_id" {
  description = "The emulated VPC."
  value       = module.network.vpc_id
}

output "buckets" {
  description = "Bucket names, keyed by purpose."
  value       = module.buckets.bucket_names
}

output "cluster_name" {
  description = "The emulated ECS cluster."
  value       = module.cluster.cluster_name
}

output "ingestion_task_family" {
  description = "The task definition family that was registered."
  value       = module.ingestion_task.family
}

output "subnet_ids" {
  description = "Subnets the local Airflow launches its tasks in."
  value       = join(",", module.network.public_subnet_ids)
}
