output "deploy_role_arn" {
  description = "Role the application repositories' deploy workflows assume."
  value       = aws_iam_role.this.arn
}
