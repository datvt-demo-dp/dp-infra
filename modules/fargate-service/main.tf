# A long-running Fargate service, optionally behind the environment's load
# balancer.
#
# Paired with `ecs-task-definition`, which owns the task's shape. The service
# itself ignores `task_definition` so that a deploy's `update-service
# --force-new-deployment` picks up the newest revision without Terraform
# rolling it back on the next apply.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

resource "aws_lb_target_group" "this" {
  count = var.load_balancer == null ? 0 : 1

  name_prefix = substr(var.service_name, 0, 6)
  port        = var.load_balancer.container_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    enabled             = true
    path                = var.load_balancer.health_check_path
    matcher             = var.load_balancer.health_check_matcher
    interval            = 30
    timeout             = 10
    healthy_threshold   = 2
    unhealthy_threshold = 5
  }

  # Nothing here holds a session server-side, and a short drain keeps a deploy
  # from taking several minutes to finish.
  deregistration_delay = 30

  tags = merge(var.tags, { Name = "${var.name_prefix}-${var.service_name}" })

  lifecycle {
    create_before_destroy = true
  }
}

# A host-header rule on the environment's shared HTTPS listener, rather than a
# listener of this service's own. TLS terminates at the load balancer, so the
# target group stays plain HTTP inside the VPC -- that is the normal shape, and
# the security group admits nothing but the load balancer anyway.
resource "aws_lb_listener_rule" "this" {
  count = var.load_balancer == null ? 0 : 1

  listener_arn = var.load_balancer.https_listener_arn
  priority     = var.load_balancer.rule_priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[0].arn
  }

  condition {
    host_header {
      values = [var.load_balancer.host_header]
    }
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-${var.service_name}" })
}

resource "aws_ecs_service" "this" {
  name            = "${var.name_prefix}-${var.service_name}"
  cluster         = var.cluster_arn
  task_definition = var.task_definition_arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"

  # One at a time, so a single-task service is replaced rather than briefly
  # doubled; Fargate charges for both while they overlap.
  deployment_minimum_healthy_percent = var.desired_count > 1 ? 50 : 0
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [var.security_group_id]
    assign_public_ip = true
  }

  dynamic "load_balancer" {
    for_each = var.load_balancer == null ? [] : [var.load_balancer]

    content {
      target_group_arn = aws_lb_target_group.this[0].arn
      container_name   = load_balancer.value.container_name
      container_port   = load_balancer.value.container_port
    }
  }

  health_check_grace_period_seconds = var.load_balancer == null ? null : var.health_check_grace_period

  enable_execute_command = var.enable_execute_command

  # Service discovery rather than a second load balancer: the mock advertising
  # API is reached only from inside the VPC, by the ingestion task, and a
  # private DNS name costs nothing.
  dynamic "service_registries" {
    for_each = var.service_discovery_arn == null ? [] : [var.service_discovery_arn]

    content {
      registry_arn = service_registries.value
    }
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-${var.service_name}" })

  lifecycle {
    ignore_changes = [
      # A deploy registers a new revision and forces a new deployment.
      task_definition,
      # The scale schedule sets this to zero out of hours.
      desired_count,
    ]
  }

  depends_on = [aws_lb_listener_rule.this]
}
