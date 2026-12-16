variable "environment" {
  description = "Environment name; prefixes every resource."
  type        = string
}

variable "discord_webhook_url" {
  description = <<-EOT
    Discord webhook the forwarder posts to.

    Left as the placeholder, the function logs and succeeds rather than failing,
    so alarms do not pile up in SNS while the real value is being set.
  EOT
  type        = string
  default     = "replace-me"
  sensitive   = true
}

variable "email_subscriptions" {
  description = "Addresses subscribed to the topic as well, as a channel that does not depend on Discord."
  type        = list(string)
  default     = []
}

variable "database_identifier" {
  description = "RDS instance to watch for low storage and replication lag. Null to skip those alarms."
  type        = string
  default     = null
}

variable "free_storage_threshold_bytes" {
  description = "Alarm when free storage falls below this. 4 GiB on a 20 GiB instance."
  type        = number
  default     = 4294967296
}

variable "replication_lag_threshold_bytes" {
  description = <<-EOT
    Alarm when the oldest replication slot is this far behind. 2 GiB.

    High enough that an hourly pipeline's ordinary backlog does not trip it,
    low enough to fire long before a 20 GiB disk is in trouble.
  EOT
  type        = number
  default     = 2147483648
}

variable "log_retention_days" {
  description = "Retention for the forwarder's own logs."
  type        = number
  default     = 14
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
