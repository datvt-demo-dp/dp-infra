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

output "listener_port" {
  description = "Port the service is reachable on, when it is behind the load balancer."
  value       = try(aws_lb_listener.this[0].port, null)
}
