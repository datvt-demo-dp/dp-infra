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

output "what_this_proves" {
  description = "An honest summary of the scope of this configuration."
  value = join(" ", [
    "The network, bucket, secret, cluster and task-definition modules apply",
    "cleanly and produce the resources they describe. It does not exercise",
    "Snowflake, RDS, the load balancer or the services: see the comment at the",
    "top of main.tf.",
  ])
}
