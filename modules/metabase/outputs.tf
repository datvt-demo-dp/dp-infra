output "ui_url" {
  description = "Where Metabase is reachable."
  value       = "https://${var.hostname}"
}

output "task_role_arn" {
  description = "Metabase's task role."
  value       = aws_iam_role.task.arn
}
