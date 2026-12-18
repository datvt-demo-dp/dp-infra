# The simulated source systems: a mock advertising API and a seeder for the
# application database.
#
# Everything in here is scaffolding for the demo, which is why it is one module
# behind one flag rather than a dozen resources interleaved with the platform's
# own. Turn `enable_simulators` off in an environment fed by something real and
# nothing else changes.
#
# The images come from vuthanhdatt/data-platform-simulators, a separate public
# repository with its own CI. They are public, so no `repositoryCredentials` --
# the GHCR pull secret exists for the private platform images and these tasks
# have no business holding it.

terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

# --- the advertising API ------------------------------------------------------
#
# A long-running service, unlike the seeder: the ads pipeline needs something to
# call whenever it runs, and that is not a thing you trigger by hand.

resource "aws_service_discovery_service" "ads_api" {
  name = "ads-api"

  dns_config {
    namespace_id = var.service_discovery_namespace_id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  # ECS reports task health, so Cloud Map must not also try to: this block,
  # empty, is what tells Cloud Map the health state comes from outside.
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

  tags = var.tags
}

# ECS Exec needs a task role even for a container that wants no AWS access of
# its own, because the SSM agent assumes the task role to open its channel.
# Scoped to exactly that and nothing more: no S3, no Secrets Manager, no logs.

data "aws_iam_policy_document" "ads_api_exec_assume" {
  count = var.enable_execute_command ? 1 : 0

  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ads_api_exec" {
  count = var.enable_execute_command ? 1 : 0

  name_prefix        = "${var.environment}-ads-api-exec-"
  assume_role_policy = data.aws_iam_policy_document.ads_api_exec_assume[0].json
  tags               = var.tags
}

data "aws_iam_policy_document" "ads_api_exec" {
  count = var.enable_execute_command ? 1 : 0

  statement {
    sid = "SessionManagerChannel"

    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]

    # These actions do not take a resource: the channel is created against the
    # session, not against a named thing, so a narrower ARN is not available.
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "ads_api_exec" {
  count = var.enable_execute_command ? 1 : 0

  name   = "exec"
  role   = aws_iam_role.ads_api_exec[0].id
  policy = data.aws_iam_policy_document.ads_api_exec[0].json
}

module "ads_api_task" {
  source = "../ecs-task-definition"

  name_prefix        = var.environment
  task_name          = "ads-api"
  aws_region         = var.aws_region
  cpu                = "256"
  memory             = "512"
  cpu_architecture   = var.cpu_architecture
  execution_role_arn = var.execution_role_arn
  # The application needs nothing: it serves numbers it made up, reads nothing
  # and writes nowhere. ECS Exec, however, is not the application -- the SSM
  # agent runs in the same task and opens its channel as the *task* role, so a
  # service with `enable_execute_command` and no task role is rejected outright
  # at CreateService with "a valid taskRoleArn is not being used". Hence a role
  # that exists only when exec does, carrying only the four channel actions.
  task_role_arn  = var.enable_execute_command ? aws_iam_role.ads_api_exec[0].arn : null
  log_group_name = var.log_group_name
  tags           = var.tags

  containers = [
    {
      name  = "ads-api"
      image = var.ads_api_image
      ports = [8000]

      environment = {
        # A deliberately unreliable upstream: the ingestion side's retry and
        # backoff are only proven by something that actually fails. dlt's REST
        # client retries 429 and 5xx and honours Retry-After, and this is what
        # exercises it in an environment rather than only in a test.
        ADS_API_RATE_LIMIT_RATE = "0.05"
        ADS_API_FAILURE_RATE    = "0.02"
        ADS_API_TICK_SECONDS    = "300"
        ADS_API_CAMPAIGNS       = "24"
        ADS_API_HISTORY_DAYS    = "180"
      }

      secrets = {
        ADS_API_KEY = var.ads_api_key_secret_arn
      }

      health_check_command     = "python -c \"import urllib.request; urllib.request.urlopen('http://localhost:8000/healthz')\""
      readonly_root_filesystem = true
    },
  ]
}

module "ads_api_service" {
  source = "../fargate-service"

  name_prefix            = var.environment
  service_name           = "ads-api"
  cluster_arn            = var.cluster_arn
  task_definition_arn    = module.ads_api_task.arn
  vpc_id                 = var.vpc_id
  subnet_ids             = var.subnet_ids
  security_group_id      = var.security_group_id
  desired_count          = 1
  enable_execute_command = var.enable_execute_command
  service_discovery_arn  = aws_service_discovery_service.ads_api.arn
  load_balancer          = null
  tags                   = var.tags
}

# --- the application-database seeder ------------------------------------------
#
# A task definition and nothing else. Nothing schedules it: no EventBridge rule,
# no Airflow DAG, no long-running service. An idle demo should cost nothing, and
# a scheduled data generator is a thing to explain rather than a thing to show.
#
# It is run by hand, with `scripts/run-seeder.sh` or the Seed workflow in the
# simulators repository, both of which `ecs run-task` this family.

module "seeder_task" {
  source = "../ecs-task-definition"

  name_prefix        = var.environment
  task_name          = "appdb-seeder"
  aws_region         = var.aws_region
  cpu                = "512"
  memory             = "1024"
  cpu_architecture   = var.cpu_architecture
  execution_role_arn = var.execution_role_arn
  task_role_arn      = var.seeder_task_role_arn
  log_group_name     = var.log_group_name
  tags               = var.tags

  containers = [
    {
      name  = "appdb-seeder"
      image = var.seeder_image
      # The image's entry point is `simulators-appdb`; a run supplies the rest.
      # Defaulting to `--help` means a task started with no override explains
      # itself and exits 0 instead of silently doing something to the database.
      command = ["--help"]

      # Unprefixed on purpose: these are the names the seeder's CLI reads
      # (`typer.Option(envvar=...)`). They were `DP_`-prefixed here for a while,
      # copied from the ingestion task, and the seeder would have started with
      # no DSN at all and failed on its first connection.
      environment = {
        ADS_API_BASE_URL = "http://${var.ads_api_host}:8000"
      }

      secrets = {
        APPDB_DSN   = var.appdb_dsn_secret_arn
        ADS_API_KEY = var.ads_api_key_secret_arn
      }

      readonly_root_filesystem = true
    },
  ]
}
