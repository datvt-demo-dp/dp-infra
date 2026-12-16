# The environment's ECS cluster, its log group and the GHCR pull credentials.
#
# Images live in GitHub Container Registry rather than ECR, so ECS needs a
# registry credential to pull them. The secret is created here and populated
# once, by hand, with a read-only GitHub token; Terraform never sees its value.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

resource "aws_ecs_cluster" "this" {
  name = "${var.name_prefix}-data-platform"

  setting {
    name  = "containerInsights"
    value = var.container_insights ? "enhanced" : "disabled"
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-data-platform" })
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name = aws_ecs_cluster.this.name

  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
    base              = 0
  }
}

resource "aws_cloudwatch_log_group" "tasks" {
  name              = "/aws/ecs/${var.name_prefix}-data-platform"
  retention_in_days = var.log_retention_days

  tags = var.tags
}

# Populated out of band with {"username": "<github-user>", "password": "<PAT>"}.
# A classic token with `read:packages` only; `ignore_changes` keeps Terraform
# from reporting a diff against the placeholder for ever.
resource "aws_secretsmanager_secret" "ghcr" {
  name_prefix             = "${var.name_prefix}/ghcr/pull-"
  description             = "Read-only GHCR credentials for ECS image pulls"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "ghcr_placeholder" {
  secret_id = aws_secretsmanager_secret.ghcr.id
  secret_string = jsonencode({
    username = "replace-me"
    password = "replace-me"
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# --- task execution role ----------------------------------------------------
# What the ECS *agent* may do: pull the image, read the secrets it injects and
# write the log stream. Distinct from the task role, which is what the
# container's own code may do.

data "aws_iam_policy_document" "task_execution_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "task_execution" {
  name_prefix        = "${var.name_prefix}-ecs-exec-"
  description        = "ECS agent role for ${var.name_prefix}"
  assume_role_policy = data.aws_iam_policy_document.task_execution_assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "task_execution_managed" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "task_execution_secrets" {
  statement {
    sid       = "ReadInjectedSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = concat([aws_secretsmanager_secret.ghcr.arn], var.readable_secret_arns)
  }

  statement {
    sid = "WriteTaskLogs"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.tasks.arn}:*"]
  }
}

resource "aws_iam_role_policy" "task_execution_secrets" {
  name_prefix = "secrets-"
  role        = aws_iam_role.task_execution.id
  policy      = data.aws_iam_policy_document.task_execution_secrets.json
}
