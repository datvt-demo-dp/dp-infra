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
#   network, S3, Secrets Manager, ECS cluster and the four task definitions.
#
# What it does not, and why:
#
#   * Snowflake. There is no local Snowflake, and pretending otherwise with a
#     stub would prove nothing. The Snowflake modules are excluded entirely
#     rather than stubbed.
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

# One task definition, to prove the module's JSON is well formed and that ECS
# accepts it. The compose stack is what actually runs the containers locally --
# `docker run` on the same image, which is the point of containerising the
# tasks in the first place.
module "ingestion_task" {
  source = "../modules/ecs-task-definition"

  name_prefix              = local.environment
  task_name                = "ingestion"
  aws_region               = "ap-southeast-2"
  cpu                      = "1024"
  memory                   = "2048"
  cpu_architecture         = "X86_64"
  execution_role_arn       = module.cluster.task_execution_role_arn
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  tags                     = local.tags

  containers = [
    {
      name    = "ingestion"
      image   = "ghcr.io/il-demo-datvt/data-platform-pipelines/ingestion:local"
      command = ["check-config"]

      environment = {
        DP_ENVIRONMENT    = local.environment
        DP_DESTINATION    = "duckdb"
        DP_STAGING_BUCKET = module.buckets.dlt_staging_bucket
      }

      secrets = {
        DP_DISCORD_WEBHOOK_URL = module.secrets.discord_webhook_arn
        DP_ADS_API_KEY         = module.secrets.ads_api_key_arn
      }

      readonly_root_filesystem = true
    },
  ]
}
