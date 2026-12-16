output "scheduled_services" {
  description = "Services covered by the schedule."
  value       = [for target in aws_appautoscaling_target.this : target.resource_id]
}

output "schedule_summary" {
  description = "Human-readable summary of when the services run."
  value       = "up at ${var.start_cron}, down at ${var.stop_cron} (${var.timezone})"
}
