output "airflow_url" {
  description = "Where the Airflow UI is reachable."
  value       = module.environment.airflow_url
}

output "metabase_url" {
  description = "Where Metabase is reachable."
  value       = module.environment.metabase_url
}

output "database_endpoint" {
  description = "RDS endpoint, reachable only from inside the VPC."
  value       = module.environment.database_endpoint
}

output "database_master_secret_arn" {
  description = "Secret holding the database credentials and the CDC pipeline's DSN."
  value       = module.environment.database_master_secret_arn
}

output "ecs_cluster_name" {
  description = "The ECS cluster."
  value       = module.environment.ecs_cluster_name
}

output "task_families" {
  description = "Task definition families Airflow launches by name."
  value       = module.environment.task_families
}

output "buckets" {
  description = "Bucket names, keyed by purpose."
  value       = module.environment.buckets
}

output "github_deploy_role_arn" {
  description = "AWS_DEPLOY_ROLE_ARN for the application repositories' GitHub Environment."
  value       = module.environment.github_deploy_role_arn
}

output "ghcr_secret_arn" {
  description = "Populate this with a read-only GHCR token before the first deploy."
  value       = module.environment.ghcr_secret_arn
}

output "secrets_to_populate" {
  description = "Secrets seeded with placeholders that must be filled in by hand."
  value       = module.environment.secrets_to_populate
}

output "snowflake" {
  description = "The Snowflake side of this environment."
  value       = module.environment.snowflake
}

output "dbt_connection" {
  description = "Values for the dbt repository's GitHub Environment secrets."
  value       = module.environment.dbt_connection
}

output "metabase_connection" {
  description = "Values for Metabase's Snowflake connection."
  value       = module.environment.metabase_connection
}

output "alarm_topic_arn" {
  description = "SNS topic the alarms publish to."
  value       = module.environment.alarm_topic_arn
}

output "scale_schedule" {
  description = "When the always-on services run."
  value       = module.environment.scale_schedule
}

output "certificate_validation_records" {
  description = "DNS records to add at the registrar so the UI certificate is issued."
  value       = module.environment.certificate_validation_records
}

output "ui_dns_records" {
  description = "CNAME records to add at the registrar so the hostnames reach the load balancer."
  value       = module.environment.ui_dns_records
}

output "airflow_admin" {
  description = "Airflow admin username and the secret holding its generated password."
  value       = module.environment.airflow_admin
}

output "airflow_admin_password_secret_arn" {
  description = "Secret holding the generated Airflow admin password."
  value       = module.environment.airflow_admin.password_secret_arn
}
