output "deploy_role_arn" {
  description = "Role the application repositories' deploy workflows assume."
  value       = aws_iam_role.this.arn
}

output "deploy_role_name" {
  description = "Name of the deploy role."
  value       = aws_iam_role.this.name
}

output "terraform_role_arn" {
  description = "Role the infra repository's plan and apply workflows assume."
  value       = try(aws_iam_role.terraform[0].arn, null)
}
