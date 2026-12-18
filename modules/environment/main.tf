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
    ingestion = "ghcr.io/${var.github_owner}/data-platform-pipelines/ingestion:${var.image_tag}"
    airflow   = "ghcr.io/${var.github_owner}/data-platform-pipelines/airflow:${var.image_tag}"
    dbt       = "ghcr.io/${var.github_owner}/data-platform-dbt:${var.image_tag}"

    # The simulated sources live in their own public repository under a
    # different owner, with their own release cadence: a change to a fake ad
    # platform has nothing to do with a platform release, and tying them to the
    # same tag would mean pretending otherwise.
    ads_api      = "ghcr.io/${var.simulators_owner}/data-platform-simulators/ads-api:${var.simulators_image_tag}"
    appdb_seeder = "ghcr.io/${var.simulators_owner}/data-platform-simulators/appdb-seeder:${var.simulators_image_tag}"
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
  certificate_domain         = var.certificate_domain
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

    # DP_STAGING_BUCKET and DP_SNOWFLAKE_STAGE_NAME are deliberately absent, so
    # dlt loads through Snowflake's *internal* stage (PUT) rather than COPYing
    # Parquet from S3. Without them `build_staging()` returns None and no AWS
    # credential enters the load path, which is the property that matters.
    #
    # The S3 path is blocked, not wrong: Snowflake cannot assume
    # `<env>-snowflake-storage`, because this AWS account is a
    # "project" under AWS's new sign-up experience and the AWS-managed
    # `ManagedAccountResourceControlPolicy` denies `sts:*` to every principal
    # outside the organization. That RCP cannot be modified and survives
    # activating advanced features. The role, bucket, integration and stage are
    # all correct and are left in place; restore these two variables once the
    # staging bucket lives in an account outside that organization. See
    # AGENTS.md.
    #
    # Note that editing this block does not by itself change anything running:
    # the task definition sets `ignore_changes = [container_definitions]`, so a
    # new revision has to be registered from the live one the way
    # data-platform-pipelines/scripts/deploy_image.sh does. Do not reach for
    # `-replace` instead -- that re-registers from `local.images`, rolling the
    # image back from the deployed `sha-` tag to `:${var.image_tag}`.
    AWS_DEFAULT_REGION = data.aws_region.current.region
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
      # Airflow overrides this per task: `ingest-app-db`, `ingest-ads` and
      # `notify` are all the same image, the same role and the same entry point.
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

      # Not read-only. dlt writes its pipeline working directory under /tmp, and
      # the obvious fix -- a writable volume mounted there -- does not work on
      # Fargate: the volume arrives as root:root 0755 whatever the image says, and
      # this container runs as uid 10001, so every write fails with "No usable
      # temporary directory". Confirmed by running `ls -ld /tmp; touch /tmp/x` in
      # the live task. Making it work would need a root init container to chmod
      # the volume; that is more moving parts than the hardening is worth here.
      readonly_root_filesystem = false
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

      # Not read-only, for the same reason as the ingestion task: dbt writes
      # target/ and logs/ under a mount that Fargate hands over as root-owned.
      readonly_root_filesystem = false
    },
  ]
}

# --- private DNS ---------------------------------------------------------------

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

  # No `health_check_custom_config`. An empty block sends nothing, so AWS stores
  # nothing and reads back null, and because the attribute is create-only every
  # later plan wants to replace the service to add what it thinks is missing --
  # a permanent diff loop. Stating `failure_threshold = 1` does not fix it
  # either: the provider deprecated the argument because AWS ignores it and
  # pins it to 1.
  #
  # Leaving it out is also not a loss. ECS does not need it: it deregisters a
  # stopped task's Cloud Map instance itself, which is why these services were
  # created and registered perfectly well with the config absent. Cloud Map
  # simply does no health evaluation of its own, and nothing here asked it to.

  tags = local.tags
}

# --- the simulated source systems ---------------------------------------------
#
# One flag, one module. Everything the demo needs in order to have data and
# everything a real deployment would delete.

module "simulators" {
  count  = var.enable_simulators ? 1 : 0
  source = "../simulators"

  environment      = var.environment
  aws_region       = data.aws_region.current.region
  cpu_architecture = var.cpu_architecture

  ads_api_image = local.images.ads_api
  seeder_image  = local.images.appdb_seeder

  cluster_arn        = module.cluster.cluster_arn
  execution_role_arn = module.cluster.task_execution_role_arn
  # The seeder writes to the source database, so it borrows the ingestion role's
  # access to that secret and nothing more. The API gets no role at all.
  seeder_task_role_arn = aws_iam_role.ingestion.arn
  log_group_name       = module.cluster.log_group_name

  service_discovery_namespace_id = aws_service_discovery_private_dns_namespace.this.id
  ads_api_host                   = local.ads_api_host

  vpc_id                 = module.network.vpc_id
  subnet_ids             = module.network.public_subnet_ids
  security_group_id      = module.network.service_security_group_id
  enable_execute_command = var.enable_execute_command

  appdb_dsn_secret_arn   = "${module.database.master_secret_arn}:dsn::"
  ads_api_key_secret_arn = module.secrets.ads_api_key_arn

  tags = local.tags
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
  execution_role_name      = module.cluster.task_execution_role_name
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  log_group_arn            = module.cluster.log_group_arn

  https_listener_arn        = module.load_balancer.https_listener_arn
  hostname                  = var.airflow_hostname
  rule_priority             = 100
  admin_email               = var.airflow_admin_email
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

  environment         = var.environment
  image               = var.metabase_image
  vpc_id              = module.network.vpc_id
  subnet_ids          = module.network.public_subnet_ids
  security_group_id   = module.network.service_security_group_id
  ecs_cluster_arn     = module.cluster.cluster_arn
  execution_role_arn  = module.cluster.task_execution_role_arn
  execution_role_name = module.cluster.task_execution_role_name
  log_group_name      = module.cluster.log_group_name

  https_listener_arn = module.load_balancer.https_listener_arn
  hostname           = var.metabase_hostname
  rule_priority      = 200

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
  github_ids          = var.github_ids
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
    [module.metabase.service_name],
    module.simulators[*].ads_api_service_name,
  )
  start_cron = var.scale_up_cron
  stop_cron  = var.scale_down_cron
  timezone   = var.scale_timezone
  tags       = local.tags
}
