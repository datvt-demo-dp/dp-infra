# Metabase on Fargate, behind its own listener port on the environment's load
# balancer, with its application database in the shared RDS instance.
#
# The default H2 database is not used, and that is not a style preference: H2
# lives on the container's own filesystem, so every Fargate deployment would
# silently destroy every saved question and dashboard in the instance.
#
# Metabase's Snowflake connection is *not* configured here. It is created once
# through the UI or the API against the `*_REPORTER` role, which can read the
# marts and nothing else. Terraform would have to hold the private key in state
# to do it, and a BI tool's warehouse credential is exactly the thing worth
# keeping out of a state file.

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

data "aws_region" "current" {}

resource "aws_secretsmanager_secret" "database_password" {
  name_prefix             = "${var.environment}/metabase/db-password-"
  description             = "Metabase application database password for ${var.environment}"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "database_password" {
  secret_id     = aws_secretsmanager_secret.database_password.id
  secret_string = var.database_password
}

# --- the admin account ------------------------------------------------------
#
# Metabase hands the admin account to whoever opens it first, and this one is on
# the internet. So the password is generated here, and a helper container claims
# the account as soon as Metabase is up. See `create-admin.sh`.

resource "random_password" "admin" {
  length = 32
  # Letters and digits only: the helper writes it into JSON with a shell script.
  special     = false
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
}

resource "aws_secretsmanager_secret" "admin_password" {
  name_prefix             = "${var.environment}/metabase/admin-password-"
  description             = "Metabase ${var.admin_email} account password for ${var.environment}"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "admin_password" {
  secret_id     = aws_secretsmanager_secret.admin_password.id
  secret_string = random_password.admin.result
}

data "aws_iam_policy_document" "task_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Metabase needs no AWS access at all -- it talks to Postgres and Snowflake.
# The role exists only so `execute-command` can reach it in nonprod.
resource "aws_iam_role" "task" {
  name_prefix        = "${var.environment}-metabase-"
  description        = "Metabase task role for ${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.task_assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "exec" {
  count = var.enable_execute_command ? 1 : 0

  role       = aws_iam_role.task.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

module "task" {
  source = "../ecs-task-definition"

  name_prefix        = var.environment
  task_name          = "metabase"
  aws_region         = data.aws_region.current.region
  cpu                = var.cpu
  memory             = var.memory
  cpu_architecture   = var.cpu_architecture
  execution_role_arn = var.execution_role_arn
  task_role_arn      = aws_iam_role.task.arn
  log_group_name     = var.log_group_name
  tags               = var.tags

  containers = [
    {
      name  = "metabase"
      image = var.image
      ports = [3000]

      environment = {
        MB_DB_TYPE   = "postgres"
        MB_DB_DBNAME = var.database_name
        MB_DB_PORT   = tostring(var.database_port)
        MB_DB_USER   = var.database_username
        MB_DB_HOST   = var.database_host
        MB_SITE_URL  = "https://${var.hostname}"

        # Metabase phones home with usage statistics by default.
        MB_ANON_TRACKING_ENABLED = "false"
        MB_CHECK_FOR_UPDATES     = "false"

        # Its JVM reads no container limit of its own, so without this it sizes
        # the heap from the *host's* memory and the task is killed on start.
        JAVA_OPTS = "-Xmx${var.jvm_heap_mb}m -XX:+UseG1GC"
      }

      secrets = {
        MB_DB_PASS = aws_secretsmanager_secret.database_password.arn
      }

      # Metabase's own readiness endpoint. The start period is generous because
      # a first boot runs its migrations before it answers anything.
      health_check_command = "curl --fail --silent http://localhost:3000/api/health || exit 1"
    },
    {
      # Runs beside Metabase, claims the admin account and exits. Not essential,
      # so its exit does not stop Metabase. On later starts it changes nothing.
      name        = "create-admin"
      image       = var.image
      essential   = false
      entry_point = ["/bin/sh", "-c"]
      command     = [file("${path.module}/create-admin.sh")]

      environment = {
        ADMIN_EMAIL = var.admin_email
        SITE_NAME   = "Data platform (${var.environment})"
      }

      secrets = {
        ADMIN_PASSWORD = aws_secretsmanager_secret.admin_password.arn
      }
    },
  ]
}

module "service" {
  source = "../fargate-service"

  name_prefix               = var.environment
  service_name              = "metabase"
  cluster_arn               = var.ecs_cluster_arn
  task_definition_arn       = module.task.arn
  vpc_id                    = var.vpc_id
  subnet_ids                = var.subnet_ids
  security_group_id         = var.security_group_id
  desired_count             = 1
  health_check_grace_period = 600
  enable_execute_command    = var.enable_execute_command
  tags                      = var.tags

  load_balancer = {
    https_listener_arn = var.https_listener_arn
    host_header        = var.hostname
    rule_priority      = var.rule_priority
    container_name     = "metabase"
    container_port     = 3000
    health_check_path  = "/api/health"
  }
}

# Granted here rather than in the cluster module: that module owns the execution
# role, and handing it this ARN would make it depend on this module while this
# module already depends on it for the role. See the cluster module's
# `task_execution_role_name` output.

data "aws_iam_policy_document" "execution_secrets" {
  statement {
    sid     = "ReadMetabaseSecrets"
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      aws_secretsmanager_secret.database_password.arn,
      aws_secretsmanager_secret.admin_password.arn,
    ]
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name_prefix = "metabase-secrets-"
  role        = var.execution_role_name
  policy      = data.aws_iam_policy_document.execution_secrets.json
}
