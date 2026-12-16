variable "name_prefix" {
  description = "Prefix for every resource name, normally the environment."
  type        = string
}

variable "container_insights" {
  description = "Container Insights. Useful, and billed per metric; off in nonprod."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "CloudWatch log retention for every task in this cluster."
  type        = number
  default     = 14
}

variable "readable_secret_arns" {
  description = <<-EOT
    Secrets the ECS agent may read to inject into containers.

    Listed explicitly rather than granted by wildcard: the agent injects
    Snowflake keys and database passwords, and that is exactly the blast radius
    worth keeping small.
  EOT
  type        = list(string)
  default     = []
}

variable "secret_recovery_window_days" {
  description = "Days Secrets Manager keeps a deleted secret. 0 so a rebuild can reuse the name."
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
