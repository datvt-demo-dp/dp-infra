# The ingestion pipelines: one task definition each.
#
# They share an image and a role, but never settings or secrets. ECS fetches
# every secret a task definition lists before it starts the container, so with
# one shared definition a single missing secret stopped every pipeline.
#
# To add a pipeline, add an entry here. The key becomes the family
# `<environment>-ingest-<key>`, which is the name `run_ingestion` in the
# pipelines repository launches. Its secrets are created in `modules/secrets`.

locals {
  # What every pipeline needs: where to load to, and where to report failures.
  #
  # dlt loads through Snowflake's *internal* stage. S3 staging is not possible in
  # this account: AWS's organization policy stops Snowflake from assuming any
  # role here. See AGENTS.md.
  ingestion_environment = {
    DP_ENVIRONMENT         = var.environment
    DP_SNOWFLAKE_ACCOUNT   = var.snowflake_account
    DP_SNOWFLAKE_USER      = module.snowflake.service_users.dlt
    DP_SNOWFLAKE_ROLE      = module.snowflake.roles.loader
    DP_SNOWFLAKE_WAREHOUSE = module.snowflake.warehouses.LOADING
    DP_SNOWFLAKE_DATABASE  = module.snowflake.database
    DP_LANDING_SCHEMA      = "landing"
    AWS_DEFAULT_REGION     = data.aws_region.current.region
  }

  ingestion_secrets = {
    DP_SNOWFLAKE_PRIVATE_KEY = module.secrets.snowflake_dlt_key_arn
    DP_DISCORD_WEBHOOK_URL   = module.secrets.discord_webhook_arn
  }

  # `cpu` and `memory` are optional; the default is `var.ingestion_cpu` and
  # `var.ingestion_memory`.
  ingestion_pipelines = {
    app-db = {
      environment = {
        DP_APPDB_SCHEMA            = "app"
        DP_APPDB_TABLES            = join(",", var.appdb_tables)
        DP_REPLICATION_SLOT        = "dlt_${var.environment}_slot"
        DP_REPLICATION_PUBLICATION = "dlt_${var.environment}_pub"
      }
      secrets = {
        # The master DSN, because logical replication requires a superuser-ish
        # role and RDS does not grant REPLICATION to anybody else.
        DP_APPDB_DSN = "${module.database.master_secret_arn}:dsn::"
      }
    }

    # No environment runs an ads API, so there is no URL or key to give it and
    # its DAG stays paused. Turning it on means adding DP_ADS_API_BASE_URL here,
    # and DP_ADS_API_KEY from `module.secrets.secret_arns["<name>"]`.
    ads = {
      environment = {}
      secrets     = {}
    }
  }
}

module "ingestion_task" {
  source   = "../ecs-task-definition"
  for_each = local.ingestion_pipelines

  name_prefix              = var.environment
  task_name                = "ingest-${each.key}"
  aws_region               = data.aws_region.current.region
  cpu                      = lookup(each.value, "cpu", var.ingestion_cpu)
  memory                   = lookup(each.value, "memory", var.ingestion_memory)
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = module.cluster.task_execution_role_arn
  task_role_arn            = aws_iam_role.ingestion.arn
  registry_credentials_arn = module.cluster.ghcr_secret_arn
  log_group_name           = module.cluster.log_group_name
  tags                     = local.tags

  containers = [
    {
      # The same name in every pipeline: the deploy swaps the image by it.
      name  = "ingestion"
      image = local.images.ingestion
      # Airflow overrides this with the pipeline's own command.
      command = ["dataplatform", "check-config"]

      environment = merge(local.ingestion_environment, each.value.environment)
      secrets     = merge(local.ingestion_secrets, each.value.secrets)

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

# There used to be one definition for every pipeline. Without this, replacing it
# is a dependency cycle. Remove it once every environment has been applied.
moved {
  from = module.ingestion_task
  to   = module.ingestion_task["app-db"]
}
