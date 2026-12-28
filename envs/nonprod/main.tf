# nonprod.
#
# A thin caller of `modules/environment`. Everything that makes this
# environment different from the other is a variable value in
# `terraform.tfvars`, and nothing else -- so "nonprod behaves like prod" is
# checkable by diffing two files rather than by reading two configurations.

terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.4"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Platform    = "data-platform"
      Environment = "nonprod"
      ManagedBy   = "terraform"
    }
  }
}

# Key-pair authentication, like every other Snowflake identity in this platform.
# The private key is read from a file outside the repository: passing it as a
# variable would put it in the plan output and in state.
provider "snowflake" {
  organization_name = var.snowflake_organization_name
  account_name      = var.snowflake_account_name
  user              = var.snowflake_terraform_user
  role              = var.snowflake_terraform_role
  authenticator     = "SNOWFLAKE_JWT"
  private_key       = file(var.snowflake_private_key_path)
}

module "environment" {
  source = "../../modules/environment"

  environment  = "nonprod"
  github_owner = var.github_owner
  github_ids   = var.github_ids
  image_tag    = var.image_tag

  vpc_cidr              = var.vpc_cidr
  allowed_ingress_cidrs = var.allowed_ingress_cidrs

  allow_destructive_operations = var.allow_destructive_operations
  enable_execute_command       = var.enable_execute_command
  container_insights           = var.container_insights
  log_retention_days           = var.log_retention_days
  cpu_architecture             = var.cpu_architecture

  database_instance_class        = var.database_instance_class
  database_allocated_storage     = var.database_allocated_storage
  database_multi_az              = var.database_multi_az
  database_backup_retention_days = var.database_backup_retention_days

  snowflake_account              = "${var.snowflake_organization_name}-${var.snowflake_account_name}"
  snowflake_dlt_public_key       = var.snowflake_dlt_public_key
  snowflake_dbt_public_key       = var.snowflake_dbt_public_key
  snowflake_metabase_public_key  = var.snowflake_metabase_public_key
  snowflake_warehouse_size       = var.snowflake_warehouse_size
  snowflake_monthly_credit_quota = var.snowflake_monthly_credit_quota
  snowflake_notify_users         = var.snowflake_notify_users

  ingestion_cpu       = var.ingestion_cpu
  ingestion_memory    = var.ingestion_memory
  dbt_cpu             = var.dbt_cpu
  dbt_memory          = var.dbt_memory
  dbt_threads         = var.dbt_threads
  airflow_api_cpu     = var.airflow_api_cpu
  airflow_api_memory  = var.airflow_api_memory
  airflow_core_cpu    = var.airflow_core_cpu
  airflow_core_memory = var.airflow_core_memory
  airflow_parallelism = var.airflow_parallelism

  metabase_image       = var.metabase_image
  metabase_cpu         = var.metabase_cpu
  metabase_memory      = var.metabase_memory
  metabase_jvm_heap_mb = var.metabase_jvm_heap_mb

  discord_webhook_url       = var.discord_webhook_url
  alarm_email_subscriptions = var.alarm_email_subscriptions

  github_oidc_provider_arn   = var.github_oidc_provider_arn
  certificate_domain         = var.certificate_domain
  airflow_hostname           = var.airflow_hostname
  metabase_hostname          = var.metabase_hostname
  airflow_admin_email        = var.airflow_admin_email
  deploy_branches            = var.deploy_branches
  allow_pull_request_deploys = var.allow_pull_request_deploys

  # The fixed demo dataset, which ends on 30 November 2026.
  appdb_tables = [
    "users", "sessions", "events",
    "workspaces", "workspace_members", "member_activity", "subscription_changes", "invoices",
  ]
  dbt_as_of_date = "2026-12-01"

  # That dataset is loaded once and changed by hand through scripts/db.sh.
  enable_simulators = false

  enable_scale_schedule = var.enable_scale_schedule
  scale_up_cron         = var.scale_up_cron
  scale_down_cron       = var.scale_down_cron
  scale_timezone        = var.scale_timezone
}
