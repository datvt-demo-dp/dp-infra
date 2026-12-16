output "ui_url" {
  description = "Where Metabase is reachable."
  value       = "http://${var.load_balancer_dns_name}:${var.listener_port}"
}

output "service_name" {
  description = "The ECS service's name."
  value       = module.service.service_name
}

output "task_role_arn" {
  description = "Metabase's task role."
  value       = aws_iam_role.task.arn
}

output "task_family" {
  description = "Task definition family."
  value       = module.task.family
}
