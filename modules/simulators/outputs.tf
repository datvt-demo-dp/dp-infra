output "ads_api_task_family" {
  description = "Task definition family of the advertising API."
  value       = module.ads_api_task.family
}

output "seeder_task_family" {
  description = "Task definition family of the seeder. `ecs run-task` this to generate activity."
  value       = module.seeder_task.family
}

output "ads_api_service_name" {
  description = "ECS service name of the advertising API."
  value       = module.ads_api_service.service_name
}

output "ads_api_internal_url" {
  description = "Where the ingestion task reaches the advertising API."
  value       = "http://${var.ads_api_host}:8000"
}
