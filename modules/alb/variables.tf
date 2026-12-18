variable "name_prefix" {
  description = "Prefix for the load balancer's name, normally the environment."
  type        = string
}

variable "subnet_ids" {
  description = "Public subnets, at least two, in different AZs."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "An application load balancer needs subnets in at least two AZs."
  }
}

variable "security_group_id" {
  description = "Security group restricting who may reach the UIs."
  type        = string
}

variable "enable_deletion_protection" {
  description = "Blocks deletion. On in prod."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}

variable "certificate_domain" {
  description = <<-EOT
    Domain the TLS certificate is issued for, normally a wildcard.

    A wildcard means one DNS validation record covers every environment and any
    hostname added later, which matters when DNS is not managed by Terraform.
  EOT
  type        = string
}

variable "certificate_validation_timeout" {
  description = <<-EOT
    How long to wait for the certificate to be validated.

    DNS lives outside this configuration, so validation depends on a record
    somebody adds by hand. The wait is what stops an unissued certificate being
    attached to the listener.
  EOT
  type        = string
  default     = "60m"
}
