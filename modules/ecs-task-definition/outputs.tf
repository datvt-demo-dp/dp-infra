output "family" {
  description = "The family name. Airflow launches by family, so it gets the latest revision."
  value       = aws_ecs_task_definition.this.family
}

output "arn" {
  description = "ARN of the revision Terraform registered."
  value       = aws_ecs_task_definition.this.arn
}

output "revision" {
  description = "Revision number Terraform registered."
  value       = aws_ecs_task_definition.this.revision
}
