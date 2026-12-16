# One complete environment: AWS and Snowflake.
#
# `envs/nonprod` and `envs/prod` are both thin callers of this module with
# different variables. Composing here rather than duplicating the wiring in each
# environment is what makes "nonprod behaves like prod" true: there is one
# description of the platform, and the differences between the environments are
# visible as a handful of variable values rather than hidden in two diverging
# root modules.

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

data "aws_region" "current" {}

locals {
  tags = merge(var.tags, {
    Environment = var.environment
    Platform    = "data-platform"
    ManagedBy   = "terraform"
  })

  images = {
    ingestion    = "ghcr.io/${var.github_owner}/data-platform-pipelines/ingestion:${var.image_tag}"
    mock_ads_api = "ghcr.io/${var.github_owner}/data-platform-pipelines/mock-ads-api:${var.image_tag}"
    airflow      = "ghcr.io/${var.github_owner}/data-platform-pipelines/airflow:${var.image_tag}"
    dbt          = "ghcr.io/${var.github_owner}/data-platform-dbt:${var.image_tag}"
  }

  ads_api_host     = "ads-api.${var.environment}.data-platform.local"
  airflow_api_host = "airflow-api.${var.environment}.data-platform.local"
}

# --- foundation -------------------------------------------------------------

module "network" {
  source = "../network"

  name_prefix             = var.environment
  aws_region              = data.aws_region.current.region
  vpc_cidr                = var.vpc_cidr
  availability_zone_count = 2
  allowed_ingress_cidrs   = var.allowed_ingress_cidrs
  tags                    = local.tags
}

module "buckets" {
  source = "../s3-buckets"

  name_prefix   = var.environment
  force_destroy = var.allow_destructive_operations
  tags          = local.tags
}

module "secrets" {
  source = "../secrets"

  name_prefix          = var.environment
  recovery_window_days = var.allow_destructive_operations ? 0 : 7
  tags                 = local.tags
}

module "database" {
  source = "../rds-postgres"

  name_prefix                  = var.environment
  subnet_ids                   = module.network.private_subnet_ids
  security_group_id            = module.network.database_security_group_id
  instance_class               = var.database_instance_class
  allocated_storage            = var.database_allocated_storage
  multi_az                     = var.database_multi_az
  backup_retention_days        = var.database_backup_retention_days
  deletion_protection          = !var.allow_destructive_operations
  apply_immediately            = var.allow_destructive_operations
  performance_insights_enabled = true
  secret_recovery_window_days  = var.allow_destructive_operations ? 0 : 7
  tags                         = local.tags
}

module "cluster" {
  source = "../ecs-cluster"

  name_prefix        = var.environment
  container_insights = var.container_insights
  log_retention_days = var.log_retention_days

  # Every secret the ECS agent may inject. Listed, not wildcarded.
  readable_secret_arns = concat(
    module.secrets.all_secret_arns,
    [module.database.master_secret_arn],
  )

  secret_recovery_window_days = var.allow_destructive_operations ? 0 : 7
  tags                        = local.tags
}

module "load_balancer" {
  source = "../alb"

  name_prefix                = var.environment
  subnet_ids                 = module.network.public_subnet_ids
  security_group_id          = module.network.alb_security_group_id
  enable_deletion_protection = !var.allow_destructive_operations
  tags                       = local.tags
}

module "alerts" {
  source = "../alerts"

  environment         = var.environment
  discord_webhook_url = var.discord_webhook_url
  email_subscriptions = var.alarm_email_subscriptions
  database_identifier = module.database.identifier
  log_retention_days  = var.log_retention_days
  tags                = local.tags
}

# --- Snowflake ---------------------------------------------------------------

module "snowflake_storage_integration" {
  source = "../snowflake-storage-integration"

  environment = var.environment
  bucket_name = module.buckets.dlt_staging_bucket
  path_prefix = "dlt-staging"
  tags        = local.tags
}

module "snowflake" {
  source = "../snowflake-environment"

  environment                  = var.environment
  dlt_public_key               = var.snowflake_dlt_public_key
  dbt_public_key               = var.snowflake_dbt_public_key
  metabase_public_key          = var.snowflake_metabase_public_key
  loading_warehouse_size       = var.snowflake_warehouse_size
  transforming_warehouse_size  = var.snowflake_warehouse_size
  reporting_warehouse_size     = var.snowflake_warehouse_size
  monthly_credit_quota         = var.snowflake_monthly_credit_quota
  notify_users                 = var.snowflake_notify_users
  storage_integration_name     = module.snowflake_storage_integration.integration_name
  storage_integration_location = module.snowflake_storage_integration.allowed_location
}

# --- pipeline task roles ------------------------------------------------------
#
# The ingestion task and the dbt runner get their own roles, not Airflow's.
# Airflow starts them; it does not do their work, and it should not hold their
# permissions.

data "aws_iam_policy_document" "task_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ingestion" {
  name_prefix        = "${var.environment}-ingestion-"
  description        = "dlt ingestion tasks for ${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.task_assume.json

  tags = local.tags
}

data "aws_iam_policy_document" "ingestion" {
  # dlt writes Parquet here and Snowflake COPYs it out again. Delete as well as
  # write, because dlt removes the staged files once they are loaded.
  statement {
    sid = "StageParquet"
    actions = [
      "s3:PutObject",
      "s3:GetObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
    ]
    resources = ["${module.buckets.bucket_arns["dlt-staging"]}/*"]
  }

  statement {
    sid       = "ListTheStagingBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [module.buckets.bucket_arns["dlt-staging"]]
  }

  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${module.cluster.log_group_arn}:*"]
  }
}

resource "aws_iam_role_policy" "ingestion" {
  name_prefix = "ingestion-"
  role        = aws_iam_role.ingestion.id
  policy      = data.aws_iam_policy_document.ingestion.json
}

resource "aws_iam_role" "dbt" {
  name_prefix        = "${var.environment}-dbt-"
  description        = "dbt runner tasks for ${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.task_assume.json

  tags = local.tags
}

data "aws_iam_policy_document" "dbt" {
  statement {
    sid = "ReadWriteArtifacts"
    actions = [
      "s3:PutObject",
      "s3:GetObject",
      "s3:DeleteObject",
    ]
    resources = ["${module.buckets.bucket_arns["dbt-artifacts"]}/*"]
  }

  statement {
    sid       = "ListTheArtifactsBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [module.buckets.bucket_arns["dbt-artifacts"]]
  }

  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${module.cluster.log_group_arn}:*"]
  }
}

resource "aws_iam_role_policy" "dbt" {
  name_prefix = "dbt-"
  role        = aws_iam_role.dbt.id
  policy      = data.aws_iam_policy_document.dbt.json
}

resource "aws_iam_role_policy_attachment" "ingestion_exec" {
  count = var.enable_execute_command ? 1 : 0

  role       = aws_iam_role.ingestion.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "dbt_exec" {
  count = var.enable_execute_command ? 1 : 0

  role       = aws_iam_role.dbt.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# --- pipeline task definitions ------------------------------------------------

locals {
  snowflake_environment = {
    DP_ENVIRONMENT         = var.environment
    DP_DESTINATION         = "snowflake"
    DP_SNOWFLAKE_ACCOUNT   = var.snowflake_account
    DP_SNOWFLAKE_USER      = module.snowflake.service_users.dlt
    DP_SNOWFLAKE_ROLE      = module.snowflake.roles.loader
    DP_SNOWFLAKE_WAREHOUSE = module.snowflake.warehouses.LOADING
    DP_SNOWFLAKE_DATABASE  = module.snowflake.database
    DP_LANDING_SCHEMA      = "landing"
    DP_STAGING_BUCKET      = module.buckets.dlt_staging_bucket
    # dlt names this stage in its COPY, so no AWS key is ever passed to
    # Snowflake. See modules/snowflake-environment for the other half.
    DP_SNOWFLAKE_STAGE_NAME = module.snowflake.dlt_stage
    AWS_DEFAULT_REGION      = data.aws_region.current.region
  }
}

module "ingestion_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "ingestion"
  aws_region               = data.aws_region.current.region
  cpu                      = var.ingestion_cpu
  memory                   = var.ingestion_memory
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = module.cluster.task_execution_role_arn
  task_role_arn            = aws_iam_role.ingestion.arn
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  tags                     = local.tags

  containers = [
    {
      name  = "ingestion"
      image = local.images.ingestion
      # Airflow overrides this per task: `ingest-app-db`, `ingest-ads`,
      # `init-replication` and so on are all the same image and the same role.
      command = ["check-config"]

      environment = merge(local.snowflake_environment, {
        DP_APPDB_SCHEMA            = "app"
        DP_APPDB_TABLES            = "users,subscriptions,sessions,events"
        DP_REPLICATION_SLOT        = "dlt_${var.environment}_slot"
        DP_REPLICATION_PUBLICATION = "dlt_${var.environment}_pub"
        DP_ADS_API_BASE_URL        = "http://${local.ads_api_host}:8000"
        DP_ADS_API_PAGE_SIZE       = "100"
      })

      secrets = {
        DP_SNOWFLAKE_PRIVATE_KEY = module.secrets.snowflake_dlt_key_arn
        DP_DISCORD_WEBHOOK_URL   = module.secrets.discord_webhook_arn
        DP_ADS_API_KEY           = module.secrets.ads_api_key_arn
        # The master DSN, because logical replication requires a superuser-ish
        # role and RDS does not grant REPLICATION to anybody else.
        DP_APPDB_DSN = "${module.database.master_secret_arn}:dsn::"
      }

      # dlt writes its pipeline working directory under /tmp, which the module
      # mounts as a writable volume, so the image itself can stay read-only.
      readonly_root_filesystem = true
    },
  ]
}

module "dbt_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "dbt-runner"
  aws_region               = data.aws_region.current.region
  cpu                      = var.dbt_cpu
  memory                   = var.dbt_memory
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = module.cluster.task_execution_role_arn
  task_role_arn            = aws_iam_role.dbt.arn
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  tags                     = local.tags

  containers = [
    {
      # The name matters: the dbt repository's deploy finds this container by
      # name to swap its image.
      name    = "dbt-runner"
      image   = local.images.dbt
      command = ["dbt", "build"]

      environment = {
        DBT_TARGET              = var.environment
        DBT_PROFILES_DIR        = "/app"
        DBT_SNOWFLAKE_ACCOUNT   = var.snowflake_account
        DBT_SNOWFLAKE_USER      = module.snowflake.service_users.dbt
        DBT_SNOWFLAKE_ROLE      = module.snowflake.roles.transformer
        DBT_SNOWFLAKE_WAREHOUSE = module.snowflake.warehouses.TRANSFORMING
        DBT_SNOWFLAKE_DATABASE  = module.snowflake.database
        DBT_SNOWFLAKE_SCHEMA    = "marts"
        DBT_THREADS             = tostring(var.dbt_threads)
        DBT_ARTIFACTS_BUCKET    = module.buckets.dbt_artifacts_bucket
        AWS_DEFAULT_REGION      = data.aws_region.current.region
      }

      secrets = {
        DBT_SNOWFLAKE_PRIVATE_KEY = module.secrets.snowflake_dbt_key_arn
        DISCORD_WEBHOOK_URL       = module.secrets.discord_webhook_arn
      }

      readonly_root_filesystem = true
    },
  ]
}

# The simulated source activity: one-shot tasks Airflow runs on a schedule, so
# the platform has something to ingest without anybody clicking anything.
module "seeder_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "appdb-seeder"
  aws_region               = data.aws_region.current.region
  cpu                      = "512"
  memory                   = "1024"
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = module.cluster.task_execution_role_arn
  task_role_arn            = aws_iam_role.ingestion.arn
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  tags                     = local.tags

  containers = [
    {
      name        = "seeder"
      image       = local.images.ingestion
      entry_point = ["dataplatform-seed"]
      command     = ["run", "--iterations", "1"]

      environment = {
        DP_ENVIRONMENT      = var.environment
        DP_APPDB_SCHEMA     = "app"
        DP_ADS_API_BASE_URL = "http://${local.ads_api_host}:8000"
      }

      secrets = {
        DP_APPDB_DSN   = "${module.database.master_secret_arn}:dsn::"
        DP_ADS_API_KEY = module.secrets.ads_api_key_arn
      }

      readonly_root_filesystem = true
    },
  ]
}

# --- the mock advertising API -------------------------------------------------

resource "aws_service_discovery_private_dns_namespace" "this" {
  name        = "${var.environment}.data-platform.local"
  description = "Private DNS for ${var.environment}"
  vpc         = module.network.vpc_id

  tags = local.tags
}

# The API server needs a private name as well as its public listener: task
# runners report their state to it, and sending that over the public load
# balancer would both leave the VPC and be refused by its security group.
resource "aws_service_discovery_service" "airflow_api" {
  name = "airflow-api"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.this.id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  health_check_custom_config {}

  tags = local.tags
}

resource "aws_service_discovery_service" "ads_api" {
  name = "ads-api"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.this.id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  # ECS reports task health, so Cloud Map must not also try to: this block,
  # empty, is what tells Cloud Map the health state comes from outside.
  health_check_custom_config {}

  tags = local.tags
}

module "mock_ads_api_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "mock-ads-api"
  aws_region               = data.aws_region.current.region
  cpu                      = "256"
  memory                   = "512"
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = module.cluster.task_execution_role_arn
  task_role_arn            = null
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  tags                     = local.tags

  containers = [
    {
      name  = "mock-ads-api"
      image = local.images.mock_ads_api
      ports = [8000]

      environment = {
        # A deliberately unreliable upstream: the ingestion client's retry and
        # backoff are only proven by something that actually fails.
        ADS_API_RATE_LIMIT_RATE = "0.05"
        ADS_API_ERROR_RATE      = "0.02"
        ADS_API_TICK_SECONDS    = "300"
        ADS_API_CAMPAIGN_COUNT  = "24"
        ADS_API_HISTORY_DAYS    = "180"
      }

      secrets = {
        ADS_API_KEY = module.secrets.ads_api_key_arn
      }

      health_check_command     = "python -c \"import urllib.request; urllib.request.urlopen('http://localhost:8000/healthz')\""
      readonly_root_filesystem = true
    },
  ]
}

module "mock_ads_api_service" {
  source = "../fargate-service"

  name_prefix            = var.environment
  service_name           = "mock-ads-api"
  cluster_arn            = module.cluster.cluster_arn
  task_definition_arn    = module.mock_ads_api_task.arn
  vpc_id                 = module.network.vpc_id
  subnet_ids             = module.network.public_subnet_ids
  security_group_id      = module.network.service_security_group_id
  desired_count          = 1
  enable_execute_command = var.enable_execute_command
  service_discovery_arn  = aws_service_discovery_service.ads_api.arn
  load_balancer          = null
  tags                   = local.tags
}

# --- Airflow and Metabase -------------------------------------------------------

module "airflow" {
  source = "../airflow"

  environment              = var.environment
  image                    = local.images.airflow
  vpc_id                   = module.network.vpc_id
  subnet_ids               = module.network.public_subnet_ids
  security_group_id        = module.network.service_security_group_id
  ecs_cluster_arn          = module.cluster.cluster_arn
  ecs_cluster_name         = module.cluster.cluster_name
  execution_role_arn       = module.cluster.task_execution_role_arn
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  log_group_arn            = module.cluster.log_group_arn

  load_balancer_arn         = module.load_balancer.arn
  load_balancer_dns_name    = module.load_balancer.dns_name
  listener_port             = 80
  api_service_discovery_arn = aws_service_discovery_service.airflow_api.arn
  api_internal_host         = local.airflow_api_host

  database_host     = module.database.address
  database_port     = module.database.port
  database_username = "dbadmin"
  database_password = jsondecode(data.aws_secretsmanager_secret_version.database_master.secret_string)["password"]

  logs_bucket       = module.buckets.airflow_bucket
  dag_bundle_bucket = module.buckets.airflow_bucket

  ingestion_task_family = module.ingestion_task.family
  dbt_task_family       = module.dbt_task.family
  seeder_task_family    = module.seeder_task.family

  passable_role_arns = [
    aws_iam_role.ingestion.arn,
    aws_iam_role.dbt.arn,
    module.cluster.task_execution_role_arn,
  ]

  fernet_key_secret_arn      = module.secrets.airflow_fernet_key_arn
  jwt_secret_arn             = module.secrets.airflow_jwt_secret_arn
  discord_webhook_secret_arn = module.secrets.discord_webhook_arn

  api_server_cpu         = var.airflow_api_cpu
  api_server_memory      = var.airflow_api_memory
  core_cpu               = var.airflow_core_cpu
  core_memory            = var.airflow_core_memory
  cpu_architecture       = var.cpu_architecture
  parallelism            = var.airflow_parallelism
  enable_execute_command = var.enable_execute_command
  alarm_topic_arns       = module.alerts.topic_arns

  secret_recovery_window_days = var.allow_destructive_operations ? 0 : 7
  tags                        = local.tags
}

data "aws_secretsmanager_secret_version" "database_master" {
  secret_id = module.database.master_secret_arn
}

module "metabase" {
  source = "../metabase"

  environment        = var.environment
  image              = var.metabase_image
  vpc_id             = module.network.vpc_id
  subnet_ids         = module.network.public_subnet_ids
  security_group_id  = module.network.service_security_group_id
  ecs_cluster_arn    = module.cluster.cluster_arn
  execution_role_arn = module.cluster.task_execution_role_arn
  log_group_name     = module.cluster.log_group_name

  load_balancer_arn      = module.load_balancer.arn
  load_balancer_dns_name = module.load_balancer.dns_name
  listener_port          = 3000

  database_host     = module.database.address
  database_port     = module.database.port
  database_username = "dbadmin"
  database_password = jsondecode(data.aws_secretsmanager_secret_version.database_master.secret_string)["password"]

  cpu                    = var.metabase_cpu
  memory                 = var.metabase_memory
  jvm_heap_mb            = var.metabase_jvm_heap_mb
  cpu_architecture       = var.cpu_architecture
  enable_execute_command = var.enable_execute_command

  secret_recovery_window_days = var.allow_destructive_operations ? 0 : 7
  tags                        = local.tags
}

# --- CI/CD access ----------------------------------------------------------

module "github_oidc" {
  source = "../iam-github-oidc"

  environment         = var.environment
  github_owner        = var.github_owner
  github_repositories = ["data-platform-pipelines", "data-platform-dbt"]
  allowed_branches    = var.deploy_branches
  allow_pull_requests = var.allow_pull_request_deploys
  oidc_provider_arn   = var.github_oidc_provider_arn
  ecs_cluster_arn     = module.cluster.cluster_arn

  passable_role_arns = [
    aws_iam_role.ingestion.arn,
    aws_iam_role.dbt.arn,
    module.cluster.task_execution_role_arn,
    module.airflow.task_role_arn,
    module.metabase.task_role_arn,
  ]

  artifact_bucket_arns = [
    module.buckets.bucket_arns["dbt-artifacts"],
    module.buckets.bucket_arns["airflow"],
  ]

  state_bucket_arn      = var.state_bucket_arn
  create_terraform_role = false
  tags                  = local.tags
}

# --- out-of-hours shutdown --------------------------------------------------

module "scale_schedule" {
  count  = var.enable_scale_schedule ? 1 : 0
  source = "../scale-schedule"

  cluster_name = module.cluster.cluster_name
  service_names = concat(
    module.airflow.service_names,
    [module.metabase.service_name, module.mock_ads_api_service.service_name],
  )
  start_cron = var.scale_up_cron
  stop_cron  = var.scale_down_cron
  timezone   = var.scale_timezone
  tags       = local.tags
}
