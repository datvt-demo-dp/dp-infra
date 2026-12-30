# The AWS half of the platform, against Floci, on a laptop.
#
# Floci is a local AWS emulator: Terraform talks to one endpoint on port 4566
# instead of the real API, and the resources it creates are real enough to apply
# against, inspect and destroy. That is worth having for one specific reason --
# a mistake in the networking or the IAM wiring shows up here in seconds
# instead of eight minutes into a real apply against a real account.
#
# What this covers, deliberately:
#
#   network, S3, Secrets Manager, ECS cluster, and the task definitions the local
#   Airflow launches.
#
# What it does not, and why:
#
#   * Snowflake. There is no local Snowflake. The tasks below load into the real
#     nonprod database, but only into the developer's own prefixed schemas.
#   * RDS, the load balancer, the services and the Lambda. Floci's support for
#     these varies by version and they need Docker-backed emulation; a run that
#     half-works is worse than one that declares its scope. `make local-apply`
#     checks the parts it can and says so.
#
# Nothing here shares state with a real environment: the backend is a local
# file, and every credential is the fake Floci accepts.

terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region     = "ap-southeast-2"
  access_key = "test"
  secret_key = "test"

  # Floci issues no real credentials and has no metadata service or account id
  # to report, so every one of these checks has to be turned off or the
  # provider refuses to start.
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  skip_region_validation      = true

  # Virtual-host-style addressing needs per-bucket DNS, which does not exist on
  # localhost.
  s3_use_path_style = true

  # Every service has to be named: an endpoint block overrides only the
  # services listed in it, and an unlisted service would silently go to the
  # real AWS.
  endpoints {
    cloudwatch       = var.floci_endpoint
    cloudwatchlogs   = var.floci_endpoint
    ec2              = var.floci_endpoint
    ecs              = var.floci_endpoint
    elbv2            = var.floci_endpoint
    iam              = var.floci_endpoint
    lambda           = var.floci_endpoint
    rds              = var.floci_endpoint
    s3               = var.floci_endpoint
    secretsmanager   = var.floci_endpoint
    servicediscovery = var.floci_endpoint
    sns              = var.floci_endpoint
    sts              = var.floci_endpoint
  }

  default_tags {
    tags = {
      Platform    = "data-platform"
      Environment = "local"
      ManagedBy   = "terraform"
    }
  }
}

locals {
  environment = "local"

  tags = {
    Platform    = "data-platform"
    Environment = local.environment
    ManagedBy   = "terraform"
  }
}

# The same pipelines as modules/environment/pipelines.tf, with local values.
locals {
  ingestion_environment = {
    DP_ENVIRONMENT         = local.environment
    DP_SNOWFLAKE_ACCOUNT   = var.snowflake_account
    DP_SNOWFLAKE_USER      = var.dev_prefix
    DP_SNOWFLAKE_ROLE      = "NONPROD_DEVELOPER"
    DP_SNOWFLAKE_WAREHOUSE = "NONPROD_LOADING_WH"
    DP_SNOWFLAKE_DATABASE  = "NONPROD"
    DP_LANDING_SCHEMA      = "${var.dev_prefix}_landing"
  }

  ingestion_pipelines = {
    app-db = {
      DP_APPDB_DSN    = "postgresql://postgres:postgres@postgres:5432/appdb"
      DP_APPDB_TABLES = join(",", var.appdb_tables)
    }
    ads = {
      # `python3 ads_api.py` on this machine, through Docker's default bridge.
      DP_ADS_API_BASE_URL = "http://172.17.0.1:8000"
      DP_ADS_API_KEY      = "local-dev-key"
    }
  }
}

module "network" {
  source = "../modules/network"

  name_prefix             = local.environment
  aws_region              = "ap-southeast-2"
  vpc_cidr                = "10.30.0.0/16"
  availability_zone_count = 2
  allowed_ingress_cidrs   = ["127.0.0.1/32"]
  tags                    = local.tags
}

module "buckets" {
  source = "../modules/s3-buckets"

  name_prefix   = local.environment
  force_destroy = true
  tags          = local.tags
}

module "secrets" {
  source = "../modules/secrets"

  name_prefix          = local.environment
  recovery_window_days = 0
  tags                 = local.tags
}

module "cluster" {
  source = "../modules/ecs-cluster"

  name_prefix                 = local.environment
  container_insights          = false
  log_retention_days          = 1
  readable_secret_arns        = module.secrets.all_secret_arns
  secret_recovery_window_days = 0
  tags                        = local.tags
}

# The developer's own Snowflake key, created with scripts/snowflake-developer.sql.
resource "aws_secretsmanager_secret" "developer_key" {
  name_prefix             = "${local.environment}/snowflake-developer-key-"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "developer_key" {
  secret_id     = aws_secretsmanager_secret.developer_key.id
  secret_string = file("../.keys/snowflake_${var.dev_prefix}_key.p8")
}

# The tasks the local Airflow launches, from images built on this machine. Floci
# starts them as containers on the compose network, so compose service names
# resolve. Same shape as modules/environment; only the values differ.
module "ingestion_task" {
  source   = "../modules/ecs-task-definition"
  for_each = local.ingestion_pipelines

  name_prefix        = local.environment
  task_name          = "ingest-${each.key}"
  aws_region         = "ap-southeast-2"
  cpu                = "1024"
  memory             = "4096"
  execution_role_arn = module.cluster.task_execution_role_arn
  log_group_name     = module.cluster.log_group_name
  tags               = local.tags

  containers = [
    {
      name    = "ingestion"
      image   = "data-platform/ingestion:local"
      command = ["dataplatform", "check-config"]

      environment = merge(local.ingestion_environment, each.value)

      secrets = {
        DP_SNOWFLAKE_PRIVATE_KEY = aws_secretsmanager_secret.developer_key.arn
      }
    },
  ]
}

# See modules/environment/pipelines.tf.
moved {
  from = module.ingestion_task
  to   = module.ingestion_task["app-db"]
}

module "dbt_task" {
  source = "../modules/ecs-task-definition"

  name_prefix        = local.environment
  task_name          = "dbt-runner"
  aws_region         = "ap-southeast-2"
  cpu                = "1024"
  memory             = "2048"
  execution_role_arn = module.cluster.task_execution_role_arn
  log_group_name     = module.cluster.log_group_name
  tags               = local.tags

  containers = [
    {
      name    = "dbt-runner"
      image   = "data-platform/dbt-runner:local"
      command = ["dbt", "build"]

      environment = {
        DBT_TARGET              = local.environment
        DBT_PROFILES_DIR        = "/app"
        DBT_DEV_PREFIX          = var.dev_prefix
        DBT_LANDING_SCHEMA      = "${var.dev_prefix}_landing"
        DBT_SNOWFLAKE_ACCOUNT   = var.snowflake_account
        DBT_SNOWFLAKE_USER      = var.dev_prefix
        DBT_SNOWFLAKE_ROLE      = "NONPROD_DEVELOPER"
        DBT_SNOWFLAKE_WAREHOUSE = "NONPROD_TRANSFORMING_WH"
        DBT_SNOWFLAKE_DATABASE  = "NONPROD"
        # The demo dataset ends on 30 November 2026. Same date as `make dev`.
        DBT_AS_OF_DATE = "2026-12-01"
      }

      secrets = {
        DBT_SNOWFLAKE_PRIVATE_KEY = aws_secretsmanager_secret.developer_key.arn
      }
    },
  ]
}
