variable "floci_endpoint" {
  description = <<-EOT
    Where Floci is listening.

    One endpoint serves every emulated service, which is why each service has to
    be named in the provider's `endpoints` block: an unlisted service would be
    sent to the real AWS.
  EOT
  type        = string
  default     = "http://localhost:4566"
}

variable "dev_prefix" {
  description = "Your prefix: the Snowflake user, its key file, and every schema you write to."
  type        = string
  default     = "dat_dev"
}

variable "snowflake_account" {
  description = "Account identifier, `<organization>-<account>`."
  type        = string
  default     = "HJLFWEB-HO45750"
}

variable "appdb_tables" {
  description = "Source tables to replicate: the app's, then the workspace product's."
  type        = list(string)
  default = [
    "users", "subscriptions", "sessions", "events",
    "workspaces", "workspace_members", "member_activity", "subscription_changes", "invoices",
  ]
}
