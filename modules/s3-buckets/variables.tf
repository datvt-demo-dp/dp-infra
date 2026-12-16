variable "name_prefix" {
  description = "Prefix for every bucket name, normally the environment."
  type        = string
}

variable "force_destroy" {
  description = <<-EOT
    Allow `terraform destroy` to empty a bucket first.

    True in nonprod so the environment can be rebuilt; false in prod, where
    deleting the dbt manifest would silently turn every pull request's slim
    build into a full one.
  EOT
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
