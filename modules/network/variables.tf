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

    Defence in depth, not the only defence: TLS terminates at the load balancer
    and both UIs require a login. Narrow it to known addresses where every
    operator has a static one; open is a legitimate choice where they do not.
  EOT
  type        = list(string)

  validation {
    condition     = length(var.allowed_ingress_cidrs) > 0
    error_message = "At least one CIDR must be allowed, or nothing can reach the UIs."
  }
}

variable "ui_listener_ports" {
  description = <<-EOT
    Load balancer listener ports to open.

    443 serves every UI, told apart by host header; 80 exists only to redirect
    to it. Nothing is served in clear text, which is what makes opening these
    to the internet acceptable.
  EOT
  type        = list(number)
  default     = [80, 443]
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
