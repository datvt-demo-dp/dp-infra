variable "name_prefix" {
  description = "Prefix for every secret name, normally the environment."
  type        = string
}

variable "recovery_window_days" {
  description = <<-EOT
    Days Secrets Manager keeps a deleted secret before erasing it.

    0 in a demo environment: a non-zero window keeps the name reserved, so a
    rebuild after a destroy fails with "a secret of this name already exists".
  EOT
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
