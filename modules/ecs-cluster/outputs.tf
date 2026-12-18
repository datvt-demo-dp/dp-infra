output "cluster_id" {
  description = "The cluster's id."
  value       = aws_ecs_cluster.this.id
}

output "cluster_name" {
  description = "The cluster's name."
  value       = aws_ecs_cluster.this.name
}

output "cluster_arn" {
  description = "The cluster's ARN."
  value       = aws_ecs_cluster.this.arn
}

output "log_group_name" {
  description = "Log group every task in this cluster writes to."
  value       = aws_cloudwatch_log_group.tasks.name
}

output "log_group_arn" {
  description = "ARN of the task log group."
  value       = aws_cloudwatch_log_group.tasks.arn
}

output "task_execution_role_arn" {
  description = "Role the ECS agent assumes to pull images and inject secrets."
  value       = aws_iam_role.task_execution.arn
}

output "ghcr_secret_arn" {
  description = "Secret holding the GHCR pull credentials. Populate it by hand."
  value       = aws_secretsmanager_secret.ghcr.arn
}

output "task_execution_role_name" {
  description = <<-EOT
    The task execution role's name, for modules that create their own injected
    secrets.

    The ARN is not enough: a module that creates a secret must also grant the
    execution role permission to read it, and `aws_iam_role_policy` takes a
    role name. Granting it from here instead would mean this module depending on
    theirs while they already depend on it for the role itself -- a cycle. The
    name travels down, each module grants access to exactly the secrets it made,
    and the dependency stays one-directional.
  EOT
  value       = aws_iam_role.task_execution.name
}
