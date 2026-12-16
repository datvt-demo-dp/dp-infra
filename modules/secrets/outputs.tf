output "secret_arns" {
  description = "ARNs of the hand-populated secrets, keyed by name."
  value       = { for key, secret in aws_secretsmanager_secret.this : key => secret.arn }
}

output "snowflake_dlt_key_arn" {
  description = "Private key for the dlt service user."
  value       = aws_secretsmanager_secret.this["snowflake-dlt-private-key"].arn
}

output "snowflake_dbt_key_arn" {
  description = "Private key for the dbt service user."
  value       = aws_secretsmanager_secret.this["snowflake-dbt-private-key"].arn
}

output "snowflake_metabase_key_arn" {
  description = "Private key for the Metabase service user."
  value       = aws_secretsmanager_secret.this["snowflake-metabase-private-key"].arn
}

output "discord_webhook_arn" {
  description = "Discord webhook the pipelines post failures to."
  value       = aws_secretsmanager_secret.this["discord-webhook-url"].arn
}

output "ads_api_key_arn" {
  description = "API key shared by the mock advertising API and its client."
  value       = aws_secretsmanager_secret.ads_api_key.arn
}

output "airflow_fernet_key_arn" {
  description = "Fernet key Airflow encrypts its connections with."
  value       = aws_secretsmanager_secret.airflow_fernet_key.arn
}

output "airflow_jwt_secret_arn" {
  description = "Secret Airflow signs its API tokens with."
  value       = aws_secretsmanager_secret.airflow_jwt_secret.arn
}

output "all_secret_arns" {
  description = "Every secret this module manages, for the ECS execution role's policy."
  value = concat(
    [for secret in aws_secretsmanager_secret.this : secret.arn],
    [
      aws_secretsmanager_secret.ads_api_key.arn,
      aws_secretsmanager_secret.airflow_fernet_key.arn,
      aws_secretsmanager_secret.airflow_jwt_secret.arn,
    ],
  )
}
