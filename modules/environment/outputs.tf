output "airflow_url" {
  description = "Where the Airflow UI is reachable. HTTPS, behind a real login."
  value       = module.airflow.ui_url
}

output "metabase_url" {
  description = "Where Metabase is reachable."
  value       = module.metabase.ui_url
}

output "database_endpoint" {
  description = "RDS endpoint. Private: reachable only from the Fargate services."
  value       = module.database.endpoint
}

output "database_master_secret_arn" {
  description = "Secret holding the database credentials and the DSN the CDC pipeline uses."
  value       = module.database.master_secret_arn
}

output "buckets" {
  description = "Bucket names, keyed by purpose."
  value       = module.buckets.bucket_names
}

output "ecs_cluster_name" {
  description = "The ECS cluster."
  value       = module.cluster.cluster_name
}

output "task_families" {
  description = "Task definition families. Airflow launches by family and so gets the latest revision."
  value = {
    ingestion    = { for name, task in module.ingestion_task : name => task.family }
    dbt_runner   = module.dbt_task.family
    airflow_init = module.airflow.init_task_family
  }
}

output "github_deploy_role_arn" {
  description = "Set this as AWS_DEPLOY_ROLE_ARN in the application repositories' GitHub Environment."
  value       = module.github_oidc.deploy_role_arn
}

output "secrets_to_populate" {
  description = "Secrets seeded with a placeholder that must be filled in by hand."
  value       = module.secrets.secret_arns
}

output "snowflake" {
  description = "Everything the pipelines and dbt need to connect to Snowflake."
  value = {
    account          = var.snowflake_account
    database         = module.snowflake.database
    warehouses       = module.snowflake.warehouses
    roles            = module.snowflake.roles
    service_users    = module.snowflake.service_users
    resource_monitor = module.snowflake.resource_monitor
  }
}

output "dbt_connection" {
  description = "Values for the dbt repository's GitHub Environment secrets."
  value       = module.snowflake.dbt_connection
}

output "metabase_connection" {
  description = "Values for Metabase's Snowflake connection, created once through its UI."
  value       = module.snowflake.metabase_connection
}

output "alarm_topic_arn" {
  description = "SNS topic the alarms publish to."
  value       = module.alerts.topic_arn
}

output "certificate_validation_records" {
  description = <<-EOT
    DNS records the certificate needs in order to be issued.

    DNS is not managed here, so these are added by hand at the registrar. A
    registrar whose host field is relative to the zone wants `name` with the
    domain suffix stripped.
  EOT
  value       = module.load_balancer.certificate_validation_records
}

output "ui_dns_records" {
  description = "CNAME records to create at the registrar so the hostnames reach the load balancer."
  value = [
    for host in [var.airflow_hostname, var.metabase_hostname] : {
      type  = "CNAME"
      name  = host
      value = module.load_balancer.dns_name
    }
  ]
}

output "airflow_admin" {
  description = "Airflow admin username and the secret holding its generated password."
  value = {
    username            = module.airflow.admin_username
    password_secret_arn = module.airflow.admin_password_secret_arn
  }
}

output "metabase_admin" {
  description = "Metabase admin email and the secret holding its generated password."
  value = {
    email               = module.metabase.admin_email
    password_secret_arn = module.metabase.admin_password_secret_arn
  }
}
