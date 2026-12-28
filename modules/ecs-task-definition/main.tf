# A Fargate task definition, with one or more containers.
#
# Terraform owns the *shape* of a task definition -- cpu, memory, roles,
# secrets, log configuration -- and a deploy from an application repository
# only swaps the image. `ignore_changes = [container_definitions]` is what makes
# that division hold: without it every `terraform apply` would roll the image
# back to whatever was committed here.
#
# Airflow launches tasks by family name, so it always gets the latest ACTIVE
# revision and never needs redeploying when an application repository ships.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

locals {
  containers = [
    for container in var.containers : {
      name       = container.name
      image      = container.image
      essential  = container.essential
      command    = container.command
      entryPoint = container.entry_point

      repositoryCredentials = var.registry_credentials_arn == null ? null : {
        credentialsParameter = var.registry_credentials_arn
      }

      portMappings = [
        for port in container.ports : {
          containerPort = port
          hostPort      = port
          protocol      = "tcp"
        }
      ]

      environment = [
        for key in sort(keys(container.environment)) : {
          name  = key
          value = container.environment[key]
        }
      ]

      # A secret is injected by the ECS agent at start-up and never appears in
      # the task definition, so it stays out of state and out of the console.
      secrets = [
        for key in sort(keys(container.secrets)) : {
          name      = key
          valueFrom = container.secrets[key]
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = var.log_group_name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "ecs"
        }
      }

      healthCheck = container.health_check_command == null ? null : {
        command  = ["CMD-SHELL", container.health_check_command]
        interval = 30
        # Airflow's check starts a whole CLI, which takes over 5 seconds on a busy
        # task and got healthy schedulers restarted.
        timeout     = 20
        retries     = 3
        startPeriod = 120
      }

      dependsOn = [
        for dependency in container.depends_on_containers : {
          containerName = dependency.name
          condition     = dependency.condition
        }
      ]

      # Read-only where the workload allows it. dlt and dbt both write their
      # working directories, so they are given a writable /tmp instead.
      readonlyRootFilesystem = container.readonly_root_filesystem
      mountPoints = container.readonly_root_filesystem ? [
        { sourceVolume = "tmp", containerPath = "/tmp", readOnly = false }
      ] : []

      ulimits = [
        { name = "nofile", softLimit = 65536, hardLimit = 65536 }
      ]
    }
  ]

  needs_tmp_volume = anytrue([for c in var.containers : c.readonly_root_filesystem])
}

resource "aws_ecs_task_definition" "this" {
  family                   = "${var.name_prefix}-${var.task_name}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = var.task_role_arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.cpu_architecture
  }

  container_definitions = jsonencode(local.containers)

  dynamic "volume" {
    for_each = local.needs_tmp_volume ? [1] : []

    content {
      name = "tmp"
    }
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-${var.task_name}" })

  lifecycle {
    # Deploys from the application repositories register new revisions with new
    # images. Terraform must not fight them.
    ignore_changes = [container_definitions]
  }
}
