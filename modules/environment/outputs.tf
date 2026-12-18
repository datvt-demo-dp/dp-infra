output "airflow_url" {
  description = "Where the Airflow UI is reachable. HTTPS, behind a real login."
  value       = module.airflow.ui_url
}

output "metabase_url" {
  description = "Where Metabase is reachable."
  value       = module.metabase.ui_url
}

output "load_balancer_dns_name" {
  description = "The load balancer's hostname."
  value       = module.load_balancer.dns_name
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
  value = merge(
    {
      ingestion    = module.ingestion_task.family
      dbt_runner   = module.dbt_task.family
      airflow_init = module.airflow.init_task_family
    },
    # Absent entirely when the simulators are off, rather than present and
    # empty: a family name that does not exist is worse than a missing key,
    # because `ecs run-task` on it fails with something that reads like a
    # permissions problem.
    var.enable_simulators ? {
      appdb_seeder = module.simulators[0].seeder_task_family
      ads_api      = module.simulators[0].ads_api_task_family
    } : {},
  )
}

output "github_deploy_role_arn" {
  description = "Set this as AWS_DEPLOY_ROLE_ARN in the application repositories' GitHub Environment."
  value       = module.github_oidc.deploy_role_arn
}

output "ghcr_secret_arn" {
  description = "Secret holding the GHCR pull credentials. Populate it before the first deploy."
  value       = module.cluster.ghcr_secret_arn
}

output "secrets_to_populate" {
  description = "Secrets seeded with a placeholder that must be filled in by hand."
  value       = module.secrets.secret_arns
}

output "snowflake" {
  description = "Everything the pipelines and dbt need to connect to Snowflake."
  value = {
    account             = var.snowflake_account
    database            = module.snowflake.database
    warehouses          = module.snowflake.warehouses
    roles               = module.snowflake.roles
    service_users       = module.snowflake.service_users
    storage_integration = module.snowflake_storage_integration.integration_name
    resource_monitor    = module.snowflake.resource_monitor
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

output "airflow_execution_api_url" {
  description = "Where task runners report their state. Private: it must not go via the load balancer."
  value       = "http://${local.airflow_api_host}:8080/execution/"
}

output "ads_api_internal_url" {
  description = "Private URL the ingestion task reaches the mock advertising API on, if it exists."
  value       = try(module.simulators[0].ads_api_internal_url, null)
}

output "scale_schedule" {
  description = "When the always-on services run, if the schedule is enabled."
  value       = try(module.scale_schedule[0].schedule_summary, "always on")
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
