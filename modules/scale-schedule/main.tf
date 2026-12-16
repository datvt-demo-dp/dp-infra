# Scales the always-on services to zero out of hours.
#
# Airflow and Metabase are the only things in this platform that run whether or
# not anything is happening, and together they are most of the bill. Idling them
# overnight and at weekends cuts a nonprod environment by roughly 60% -- and
# unlike "remember to turn it off", it happens.
#
# Application Auto Scaling rather than EventBridge plus a Lambda: there is no
# function to write, package or keep patched, and the schedule is visible as
# infrastructure rather than buried in code.
#
# Not used in prod. A scheduler that is off cannot catch up a missed run, and a
# platform whose prod pipelines only work during office hours is not a platform.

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
  services = { for name in var.service_names : name => name }
}

resource "aws_appautoscaling_target" "this" {
  for_each = local.services

  service_namespace  = "ecs"
  resource_id        = "service/${var.cluster_name}/${each.value}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = 0
  max_capacity       = var.max_capacity

  tags = var.tags
}

resource "aws_appautoscaling_scheduled_action" "start" {
  for_each = local.services

  name               = "${each.value}-start"
  service_namespace  = aws_appautoscaling_target.this[each.key].service_namespace
  resource_id        = aws_appautoscaling_target.this[each.key].resource_id
  scalable_dimension = aws_appautoscaling_target.this[each.key].scalable_dimension

  schedule = "cron(${var.start_cron})"
  timezone = var.timezone

  scalable_target_action {
    min_capacity = var.running_capacity
    max_capacity = var.max_capacity
  }
}

resource "aws_appautoscaling_scheduled_action" "stop" {
  for_each = local.services

  name               = "${each.value}-stop"
  service_namespace  = aws_appautoscaling_target.this[each.key].service_namespace
  resource_id        = aws_appautoscaling_target.this[each.key].resource_id
  scalable_dimension = aws_appautoscaling_target.this[each.key].scalable_dimension

  schedule = "cron(${var.stop_cron})"
  timezone = var.timezone

  scalable_target_action {
    min_capacity = 0
    max_capacity = 0
  }
}
