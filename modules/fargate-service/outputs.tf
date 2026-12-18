output "service_name" {
  description = "The service's name."
  value       = aws_ecs_service.this.name
}

output "service_arn" {
  description = "The service's ARN."
  value       = aws_ecs_service.this.id
}

output "target_group_arn" {
  description = "Target group ARN, when the service is behind the load balancer."
  value       = try(aws_lb_target_group.this[0].arn, null)
}

output "listener_rule_arn" {
  description = "Host-header rule routing to this service, when it is behind the load balancer."
  value       = try(aws_lb_listener_rule.this[0].arn, null)
}
