# Airflow on Fargate: an API server behind the load balancer, and a single
# "core" task holding the scheduler, DAG processor and triggerer.
#
# Three processes in one task rather than three services, because with
# LocalExecutor they must share nothing but the metadata database and running
# them separately triples the per-task Fargate overhead for no benefit at this
# size. The split that matters -- UI from scheduling -- is kept, so a browser
# cannot stall the scheduler.
#
# LocalExecutor rather than Celery or the ECS executor: the scheduler runs no
# user code. Every DAG task is an `EcsRunTaskOperator` in deferrable mode, so
# the work happens in its own Fargate task with its own image, its own IAM role
# and its own logs, and the scheduler only waits on an event. That is what makes
# a pipeline task debuggable: `docker run` the same image locally and it does
# the same thing.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  # The metadata connection is assembled here rather than asked for, so the
  # caller passes a password rather than a hand-built URL. The password is
  # already in Terraform state -- RDS generated it -- so storing the assembled
  # string in Secrets Manager adds no new exposure, and it keeps the value out
  # of the task definition, where it would be visible in the console.
  sql_alchemy_conn = format(
    "postgresql+psycopg2://%s:%s@%s:%s/%s",
    var.database_username,
    urlencode(var.database_password),
    var.database_host,
    var.database_port,
    var.database_name,
  )

  common_environment = {
    # Shared, not api-server-only. The `airflow users` CLI resolves its
    # security manager from this: with the auth manager unset it falls back to
    # AirflowSecurityManagerV2, whose API has no `find_role` or
    # `get_all_users`, and the init task dies on an AttributeError after the
    # migrations have already succeeded. The scheduler needs it too, to resolve
    # permissions the same way the api-server does.
    AIRFLOW__CORE__AUTH_MANAGER = "airflow.providers.fab.auth_manager.fab_auth_manager.FabAuthManager"

    AIRFLOW__CORE__EXECUTOR                 = "LocalExecutor"
    AIRFLOW__CORE__LOAD_EXAMPLES            = "False"
    AIRFLOW__CORE__DAGS_FOLDER              = "/opt/airflow/dags"
    AIRFLOW__CORE__PARALLELISM              = tostring(var.parallelism)
    AIRFLOW__CORE__MAX_ACTIVE_TASKS_PER_DAG = tostring(var.parallelism)
    AIRFLOW__CORE__DEFAULT_TIMEZONE         = "UTC"
    AIRFLOW__API__EXPOSE_CONFIG             = "False"

    # Two URLs, for two different audiences, and conflating them is the mistake
    # worth avoiding here.
    #
    # `api.base_url` is what a *browser* sees: the load balancer, because that
    # is what the links in the UI and the log viewer must point at.
    #
    # `core.execution_api_server_url` is what a *task runner* reports its state
    # to. Its default is `{api.base_url}/execution/`, which would send that
    # traffic out to the public load balancer -- whose security group admits
    # only the allow-listed CIDRs, so every task would hang and then fail.
    # Pointing it at the API server's private DNS name keeps task execution
    # inside the VPC, where it belongs.
    AIRFLOW__API__BASE_URL                  = "https://${var.hostname}"
    AIRFLOW__CORE__EXECUTION_API_SERVER_URL = "http://${var.api_internal_host}:8080/execution/"

    # Task logs go to S3 so they survive the task that wrote them. Without this
    # a failed Fargate task takes its Airflow-side log with it, and the only
    # record is in CloudWatch under a stream name nobody can guess.
    AIRFLOW__LOGGING__REMOTE_LOGGING         = "True"
    AIRFLOW__LOGGING__REMOTE_BASE_LOG_FOLDER = "s3://${var.logs_bucket}/airflow-task-logs"
    AIRFLOW__LOGGING__REMOTE_LOG_CONN_ID     = "aws_default"
    AIRFLOW__LOGGING__DELETE_LOCAL_LOGS      = "True"
    AIRFLOW__LOGGING__ENCRYPT_S3_LOGS        = "False"

    # The task role already carries the permissions, so the connection needs no
    # credentials -- only the region.
    AWS_DEFAULT_REGION = data.aws_region.current.region

    # Read by `dags/common/config.py` to build each EcsRunTaskOperator.
    DP_ENVIRONMENT               = var.environment
    DP_ECS_CLUSTER               = var.ecs_cluster_name
    DP_SUBNET_IDS                = join(",", var.subnet_ids)
    DP_SECURITY_GROUP_IDS        = var.security_group_id
    DP_INGESTION_TASK_DEFINITION = var.ingestion_task_family
    DP_DBT_TASK_DEFINITION       = var.dbt_task_family
    DP_TASK_LOG_GROUP            = var.log_group_name
    DP_AWS_REGION                = data.aws_region.current.region
  }

  common_secrets = {
    AIRFLOW__DATABASE__SQL_ALCHEMY_CONN = aws_secretsmanager_secret.sql_alchemy_conn.arn
    AIRFLOW__CORE__FERNET_KEY           = var.fernet_key_secret_arn
    AIRFLOW__API_AUTH__JWT_SECRET       = var.jwt_secret_arn
    DP_DISCORD_WEBHOOK_URL              = var.discord_webhook_secret_arn
  }
}

resource "aws_secretsmanager_secret" "sql_alchemy_conn" {
  name_prefix             = "${var.environment}/airflow/sql-alchemy-conn-"
  description             = "Airflow metadata database connection for ${var.environment}"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "sql_alchemy_conn" {
  secret_id     = aws_secretsmanager_secret.sql_alchemy_conn.id
  secret_string = local.sql_alchemy_conn
}

# --- the admin account's password -------------------------------------------
#
# Generated here, like the RDS master password and the Fernet key, and for the
# same reason: the init task needs it at the moment it creates the user, and
# there is no earlier point at which a human could supply one. It is therefore
# in the state file. The runbook says to change it from the Airflow UI after
# the first login, which is the only thing that actually removes it from state.

resource "random_password" "admin" {
  length = 32
  # Airflow's CLI takes the password as an argument and bash sees it first;
  # excluding quotes and backslashes keeps a generated value from ending the
  # argument early.
  override_special = "!#%*+-=?_~"
}

resource "aws_secretsmanager_secret" "admin_password" {
  name_prefix             = "${var.environment}/airflow/admin-password-"
  description             = "Airflow ${var.admin_username} account password for ${var.environment}"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "admin_password" {
  secret_id     = aws_secretsmanager_secret.admin_password.id
  secret_string = random_password.admin.result
}

# --- task role --------------------------------------------------------------
# What Airflow's own processes may do. Narrower than it looks: Airflow starts
# tasks and reads their logs, and that is all. It cannot read the Snowflake keys
# -- those are injected into the ingestion and dbt tasks by the ECS agent, under
# the execution role, and Airflow never sees them.

data "aws_iam_policy_document" "task_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "task" {
  name_prefix        = "${var.environment}-airflow-"
  description        = "Airflow's own task role for ${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.task_assume.json

  tags = var.tags
}

data "aws_iam_policy_document" "task" {
  statement {
    sid     = "RunPipelineTasks"
    actions = ["ecs:RunTask", "ecs:StopTask"]

    # The two families the DAGs actually launch, not `${var.environment}-*`.
    # The wildcard also covered the application-database seeder, and Airflow has
    # no business writing to a source system -- the seeder is run by hand, from
    # the repository that owns it. A permission nobody uses is a permission
    # nobody notices being used.
    #
    # The trailing `*` is the revision: a task-definition ARN ends `:<revision>`,
    # and the DAGs name the family so that ECS resolves the latest one.
    resources = [
      for family in [var.ingestion_task_family, var.dbt_task_family] :
      "arn:aws:ecs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:task-definition/${family}*"
    ]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  # Task ARNs carry a random id generated at run time, so they cannot be named
  # in advance; the cluster condition is what actually bounds these, to this
  # environment's cluster.
  statement {
    sid       = "WatchPipelineTasks"
    actions   = ["ecs:DescribeTasks", "ecs:ListTasks"]
    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  # ecs:DescribeTaskDefinition takes no resource and supports no condition key
  # at all -- AWS does not offer a way to narrow it. It is read-only over task
  # definitions, which hold no secret values, only the ARNs of secrets.
  statement {
    sid       = "ReadTaskDefinitions"
    actions   = ["ecs:DescribeTaskDefinition"]
    resources = ["*"]
  }

  # Starting a task hands a role to ECS. Scoped to this environment's task and
  # execution roles, and to ECS, so Airflow cannot pass a role to anything else.
  statement {
    sid       = "PassTaskRoles"
    actions   = ["iam:PassRole"]
    resources = var.passable_role_arns

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }

  statement {
    sid = "ReadPipelineTaskLogs"
    actions = [
      "logs:GetLogEvents",
      "logs:DescribeLogStreams",
      "logs:FilterLogEvents",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${var.log_group_arn}:*"]
  }

  statement {
    sid = "StoreTaskLogsInS3"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = ["arn:aws:s3:::${var.logs_bucket}/airflow-task-logs/*"]
  }

  statement {
    sid       = "ListTheLogsBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:aws:s3:::${var.logs_bucket}"]
  }

  dynamic "statement" {
    for_each = var.dag_bundle_bucket == null ? [] : [var.dag_bundle_bucket]

    content {
      sid       = "ReadTheDagBundle"
      actions   = ["s3:GetObject", "s3:ListBucket"]
      resources = ["arn:aws:s3:::${statement.value}", "arn:aws:s3:::${statement.value}/*"]
    }
  }
}

resource "aws_iam_role_policy" "task" {
  name_prefix = "airflow-"
  role        = aws_iam_role.task.id
  policy      = data.aws_iam_policy_document.task.json
}

# Lets `aws ecs execute-command` open a shell in a running task. Enabled only
# where `enable_execute_command` is on, which is nonprod.
resource "aws_iam_role_policy_attachment" "exec" {
  count = var.enable_execute_command ? 1 : 0

  role       = aws_iam_role.task.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# --- initialisation task ----------------------------------------------------
# Run once per environment, by hand or from the runbook, before the services
# start. It creates the Airflow and Metabase databases -- RDS creates only
# `appdb` -- and then migrates Airflow's schema.
#
# A one-shot task rather than an init container on the services: a migration
# that runs on every service start is a migration that races itself when two
# tasks start at once.

module "init_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "airflow-init"
  aws_region               = data.aws_region.current.region
  cpu                      = "512"
  memory                   = "1024"
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = aws_iam_role.task.arn
  registry_credentials_arn = var.registry_credentials_arn
  log_group_name           = var.log_group_name
  tags                     = var.tags

  containers = [
    {
      name  = "airflow-init"
      image = var.image
      # The official Airflow image ships psycopg2, so the databases can be
      # created without adding a client to it.
      entry_point = ["/bin/bash", "-c"]
      command     = [local.init_command]
      environment = local.common_environment
      secrets = merge(local.common_secrets, {
        AIRFLOW_ADMIN_PASSWORD = aws_secretsmanager_secret.admin_password.arn
      })
    },
  ]
}

locals {
  # RDS creates only `appdb`; Airflow and Metabase each need their own database.
  create_databases_py = <<-PY
    import os
    from urllib.parse import unquote, urlparse

    import psycopg2

    url = urlparse(
        os.environ["AIRFLOW__DATABASE__SQL_ALCHEMY_CONN"].replace(
            "postgresql+psycopg2", "postgresql"
        )
    )

    # `unquote`, because the connection string is built with the password
    # percent-encoded and `urlparse` does not decode it: `.password` hands back
    # the raw `ab%23cd` substring, which psycopg2 would then send verbatim as
    # the password. The generated password draws from `!#$%&*()-_=+[]{}<>:?`,
    # most of which gets escaped, so at 32 characters this fails nearly always
    # rather than occasionally -- with "password authentication failed for user
    # dbadmin", which reads like a wrong secret rather than a parsing bug.
    #
    # SQLAlchemy decodes it correctly, which is why `airflow db migrate` is
    # unaffected and only this bootstrap sees it.
    connection = psycopg2.connect(
        host=url.hostname,
        port=url.port,
        user=unquote(url.username),
        password=unquote(url.password),
        dbname="appdb",
    )
    connection.autocommit = True
    with connection.cursor() as cursor:
        for name in ("${var.database_name}", "${var.metabase_database_name}"):
            cursor.execute("select 1 from pg_database where datname = %s", (name,))
            if cursor.fetchone() is None:
                cursor.execute('create database "' + name + '"')
                print("created " + name)
            else:
                print(name + " already exists")
  PY

  # The script is passed base64-encoded rather than inline: a nested heredoc
  # inside a container command is a quoting accident waiting to happen, and this
  # keeps the Python above readable as Python.
  # `fab-db migrate` creates the `ab_*` and `session` tables the FAB auth
  # manager needs. It runs after `db migrate` and before any user is created;
  # creating a user first fails on the missing tables.
  #
  # `users create` is guarded rather than `|| true`: a genuine failure should
  # stop the task, and only "it already exists" should be tolerated.
  init_command = join(" && ", [
    "python -c \"$(echo ${base64encode(local.create_databases_py)} | base64 -d)\"",
    "airflow db migrate",
    "airflow fab-db migrate",
    join(" ", [
      "if airflow users list --output json | grep -q '\"username\": \"${var.admin_username}\"';",
      "then echo 'Admin user already exists.';",
      "else airflow users create",
      "--username '${var.admin_username}'",
      "--firstname Platform --lastname Admin",
      "--role Admin",
      "--email '${var.admin_email}'",
      "--password \"$AIRFLOW_ADMIN_PASSWORD\";",
      "fi",
    ]),
    "echo 'Airflow metadata database is ready.'",
  ])
}

# --- API server -------------------------------------------------------------

module "api_server_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "airflow-api-server"
  aws_region               = data.aws_region.current.region
  cpu                      = var.api_server_cpu
  memory                   = var.api_server_memory
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = aws_iam_role.task.arn
  registry_credentials_arn = var.registry_credentials_arn
  log_group_name           = var.log_group_name
  tags                     = var.tags

  containers = [
    {
      name    = "api-server"
      image   = var.image
      command = ["api-server"]
      ports   = [8080]
      environment = merge(local.common_environment, {
        # Real accounts, stored in Airflow's own database, with roles. This
        # replaces SimpleAuthManager + ALL_ADMINS, which was not weak
        # authentication but the absence of authentication, and which is why
        # the load balancer's ingress CIDR used to be the only control.

        # TLS terminates at the load balancer, so the API server sees plain
        # HTTP and would otherwise build `http://` redirects -- which the
        # browser follows, the redirect listener bounces back to HTTPS, and
        # login loops forever. ProxyFix makes it trust the load balancer's
        # X-Forwarded-Proto. These keys live in the `fab` section, not
        # `webserver`; verified against apache-airflow-providers-fab 3.12.0,
        # which is what the 3.4.1 constraint file pins.
        AIRFLOW__FAB__ENABLE_PROXY_FIX  = "True"
        AIRFLOW__FAB__PROXY_FIX_X_FOR   = "1"
        AIRFLOW__FAB__PROXY_FIX_X_PROTO = "1"
        AIRFLOW__FAB__PROXY_FIX_X_HOST  = "1"
        AIRFLOW__FAB__PROXY_FIX_X_PORT  = "1"

        # Defaults to False, which would let the session cookie travel over
        # plain HTTP. There is no plain HTTP here, but a cookie that is allowed
        # to leak is a cookie that eventually does.
        AIRFLOW__FAB__COOKIE_SECURE   = "True"
        AIRFLOW__FAB__COOKIE_SAMESITE = "Lax"

        AIRFLOW__API__WORKERS = "2"
      })
      secrets              = local.common_secrets
      health_check_command = "curl --fail --silent http://localhost:8080/api/v2/monitor/health || exit 1"
    },
  ]
}

module "api_server_service" {
  source = "../fargate-service"

  name_prefix               = var.environment
  service_name              = "airflow-api"
  cluster_arn               = var.ecs_cluster_arn
  task_definition_arn       = module.api_server_task.arn
  vpc_id                    = var.vpc_id
  subnet_ids                = var.subnet_ids
  security_group_id         = var.security_group_id
  desired_count             = 1
  health_check_grace_period = 300
  enable_execute_command    = var.enable_execute_command
  service_discovery_arn     = var.api_service_discovery_arn
  tags                      = var.tags

  load_balancer = {
    https_listener_arn = var.https_listener_arn
    host_header        = var.hostname
    rule_priority      = var.rule_priority
    container_name     = "api-server"
    container_port     = 8080
    health_check_path  = "/api/v2/monitor/health"
  }
}

# --- scheduler, DAG processor and triggerer ---------------------------------

module "core_task" {
  source = "../ecs-task-definition"

  name_prefix              = var.environment
  task_name                = "airflow-core"
  aws_region               = data.aws_region.current.region
  cpu                      = var.core_cpu
  memory                   = var.core_memory
  cpu_architecture         = var.cpu_architecture
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = aws_iam_role.task.arn
  registry_credentials_arn = var.registry_credentials_arn
  log_group_name           = var.log_group_name
  tags                     = var.tags

  containers = [
    {
      name                 = "scheduler"
      image                = var.image
      command              = ["scheduler"]
      environment          = local.common_environment
      secrets              = local.common_secrets
      health_check_command = "airflow jobs check --job-type SchedulerJob --local --limit 1 || exit 1"
    },
    {
      name        = "dag-processor"
      image       = var.image
      command     = ["dag-processor"]
      environment = local.common_environment
      secrets     = local.common_secrets
    },
    {
      # Deferred `EcsRunTaskOperator`s wait here instead of in a worker slot, so
      # a six-hour ingestion occupies no parallelism while it runs.
      name        = "triggerer"
      image       = var.image
      command     = ["triggerer"]
      environment = local.common_environment
      secrets     = local.common_secrets
    },
  ]
}

module "core_service" {
  source = "../fargate-service"

  name_prefix            = var.environment
  service_name           = "airflow-core"
  cluster_arn            = var.ecs_cluster_arn
  task_definition_arn    = module.core_task.arn
  vpc_id                 = var.vpc_id
  subnet_ids             = var.subnet_ids
  security_group_id      = var.security_group_id
  desired_count          = 1
  enable_execute_command = var.enable_execute_command
  tags                   = var.tags
  load_balancer          = null
}

# A scheduler that has stopped heartbeating stops scheduling, and nothing else
# notices: the UI stays up and the DAGs simply never run. This is the alarm that
# catches it.
resource "aws_cloudwatch_metric_alarm" "core_service_down" {
  alarm_name          = "${var.environment}-airflow-core-not-running"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "RunningTaskCount"
  namespace           = "ECS/ContainerInsights"
  period              = 300
  statistic           = "Average"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_description   = "Airflow's scheduler, DAG processor and triggerer are not running."

  dimensions = {
    ClusterName = var.ecs_cluster_name
    ServiceName = module.core_service.service_name
  }

  alarm_actions = var.alarm_topic_arns
  ok_actions    = var.alarm_topic_arns

  tags = var.tags
}

# The execution role is created by the cluster module, which cannot be given
# these ARNs without depending on this module in return. So the grant is made
# here, over exactly the two secrets this module creates and nothing else.
#
# Without it the api-server never starts: the agent fetches injected secrets
# before the container runs, so a missing grant is not a degraded Airflow but
# "ResourceInitializationError: unable to pull secrets" and a task that dies
# before its first log line.

data "aws_iam_policy_document" "execution_secrets" {
  statement {
    sid     = "ReadAirflowSecrets"
    actions = ["secretsmanager:GetSecretValue"]

    resources = [
      aws_secretsmanager_secret.sql_alchemy_conn.arn,
      aws_secretsmanager_secret.admin_password.arn,
    ]
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name_prefix = "airflow-secrets-"
  role        = var.execution_role_name
  policy      = data.aws_iam_policy_document.execution_secrets.json
}
