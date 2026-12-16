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
