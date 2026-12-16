variable "name_prefix" {
  description = "Prefix for every resource name, normally the environment."
  type        = string
}

variable "aws_region" {
  description = "Region, needed for the S3 gateway endpoint's service name."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR for the VPC. /16 gives room for the /20 subnets below."
  type        = string

  validation {
    condition     = can(cidrsubnet(var.vpc_cidr, 4, 15))
    error_message = "vpc_cidr must be a CIDR with room for at least 16 /20 subnets, such as a /16."
  }
}

variable "availability_zone_count" {
  description = "How many AZs to spread across. Two is the minimum an ALB accepts."
  type        = number
  default     = 2

  validation {
    condition     = var.availability_zone_count >= 2 && var.availability_zone_count <= 4
    error_message = "availability_zone_count must be between 2 and 4."
  }
}

variable "allowed_ingress_cidrs" {
  description = <<-EOT
    Networks allowed to reach the Airflow UI and Metabase.

    There is no TLS and no custom domain in this platform, so this is the only
    thing standing between the UIs and the internet. Narrow it to your own
    address rather than leaving it open.
  EOT
  type        = list(string)

  validation {
    condition     = length(var.allowed_ingress_cidrs) > 0
    error_message = "At least one CIDR must be allowed, or nothing can reach the UIs."
  }
}

variable "ui_listener_ports" {
  description = "Load balancer listener ports to open: one per user interface."
  type        = list(number)
  default     = [80, 3000]
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
