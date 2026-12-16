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
