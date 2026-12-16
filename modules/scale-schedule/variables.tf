variable "cluster_name" {
  description = "ECS cluster holding the services."
  type        = string
}

variable "service_names" {
  description = "Services to scale on a schedule."
  type        = list(string)
}

variable "running_capacity" {
  description = "Desired count during working hours."
  type        = number
  default     = 1
}

variable "max_capacity" {
  description = "Upper bound. Fixed at the running capacity; this schedule exists to save money, not to autoscale."
  type        = number
  default     = 1
}

variable "start_cron" {
  description = <<-EOT
    When to start the services, as an Application Auto Scaling cron expression
    *without* the `cron(...)` wrapper.

    Note the six fields and the `?` for day-of-week: AWS cron is not Unix cron.
  EOT
  type        = string
  default     = "0 8 ? * MON-FRI *"
}

variable "stop_cron" {
  description = "When to stop them."
  type        = string
  default     = "0 20 ? * MON-FRI *"
}

variable "timezone" {
  description = "Timezone the schedules are read in. UTC by default; set it to where you actually are."
  type        = string
  default     = "UTC"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
