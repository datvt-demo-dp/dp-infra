output "ui_url" {
  description = "Where the Airflow UI is reachable."
  value       = "http://${var.load_balancer_dns_name}:${var.listener_port}"
}

output "task_role_arn" {
  description = "Airflow's own task role."
  value       = aws_iam_role.task.arn
}

output "init_task_family" {
  description = "One-shot task that creates the databases and migrates Airflow's schema."
  value       = module.init_task.family
}

output "api_service_name" {
  description = "ECS service running the API server."
  value       = module.api_server_service.service_name
}

output "core_service_name" {
  description = "ECS service running the scheduler, DAG processor and triggerer."
  value       = module.core_service.service_name
}

output "sql_alchemy_conn_secret_arn" {
  description = "Secret holding the metadata database connection."
  value       = aws_secretsmanager_secret.sql_alchemy_conn.arn
}

output "service_names" {
  description = "Both services, for the out-of-hours scale schedule."
  value       = [module.api_server_service.service_name, module.core_service.service_name]
}
