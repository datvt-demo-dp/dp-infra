output "integration_name" {
  description = "The storage integration's name, passed to dlt as its stage integration."
  value       = snowflake_storage_integration_aws.this.name
}

output "role_arn" {
  description = "Role Snowflake assumes to read the staging prefix."
  value       = aws_iam_role.this.arn
}

output "external_id" {
  description = "External id the trust policy requires."
  value       = local.external_id
}

output "snowflake_iam_user_arn" {
  description = "Snowflake's own IAM user, for checking the trust by hand."
  value       = snowflake_storage_integration_aws.this.describe_output[0].iam_user_arn
}

output "allowed_location" {
  description = "The S3 location the integration is scoped to."
  value       = local.allowed_location
}
