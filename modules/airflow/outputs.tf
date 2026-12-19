output "ui_url" {
  description = "Where the Airflow UI is reachable."
  value       = "https://${var.hostname}"
}

output "task_role_arn" {
  description = "Airflow's own task role."
  value       = aws_iam_role.task.arn
}

output "init_task_family" {
  description = "One-shot task that creates the databases and migrates Airflow's schema."
  value       = module.init_task.family
}

output "service_names" {
  description = "Both services, for the out-of-hours scale schedule."
  value       = [module.api_server_service.service_name, module.core_service.service_name]
}

output "admin_password_secret_arn" {
  description = "Secret holding the generated Airflow admin password."
  value       = aws_secretsmanager_secret.admin_password.arn
}

output "admin_username" {
  description = "Username of the Airflow admin account the init task creates."
  value       = var.admin_username
}
