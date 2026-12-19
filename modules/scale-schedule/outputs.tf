
output "schedule_summary" {
  description = "Human-readable summary of when the services run."
  value       = "up at ${var.start_cron}, down at ${var.stop_cron} (${var.timezone})"
}
