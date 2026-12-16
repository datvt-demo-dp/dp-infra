output "state_bucket" {
  description = "Put this in each environment's backend block as `bucket`."
  value       = aws_s3_bucket.state.id
}

output "state_bucket_arn" {
  description = "Pass this to each environment as `state_bucket_arn`."
  value       = aws_s3_bucket.state.arn
}

output "oidc_provider_arn" {
  description = "Pass this to each environment as `github_oidc_provider_arn`."
  value       = local.oidc_provider_arn
}

output "terraform_role_arn" {
  description = "Set this as AWS_TERRAFORM_ROLE_ARN in the infra repository's secrets."
  value       = aws_iam_role.terraform.arn
}

output "next_steps" {
  description = "What to do once this has applied."
  value = join("\n", [
    "1. Put ${aws_s3_bucket.state.id} in envs/*/backend.tf as `bucket`.",
    "2. Set AWS_TERRAFORM_ROLE_ARN=${aws_iam_role.terraform.arn} in the infra repository.",
    "3. Pass github_oidc_provider_arn=${local.oidc_provider_arn} and state_bucket_arn to each environment.",
    "4. cd ../envs/nonprod && terraform init && terraform apply",
  ])
}
