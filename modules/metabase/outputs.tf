output "ui_url" {
  description = "Where Metabase is reachable."
  value       = "https://${var.hostname}"
}

output "task_role_arn" {
  description = "Metabase's task role."
  value       = aws_iam_role.task.arn
}

output "admin_email" {
  description = "Login of the admin account."
  value       = var.admin_email
}

output "admin_password_secret_arn" {
  description = "Secret holding the generated admin password."
  value       = aws_secretsmanager_secret.admin_password.arn
}
