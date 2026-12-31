variable "name_prefix" {
  description = "Prefix for every resource name, normally the environment."
  type        = string
}

variable "service_name" {
  description = "Service name; becomes `<name_prefix>-<service_name>`."
  type        = string
}

variable "cluster_arn" {
  description = "ECS cluster to run in."
  type        = string
}

variable "task_definition_arn" {
  description = "Task definition to start from. Later deploys replace it."
  type        = string
}

variable "vpc_id" {
  description = "VPC, needed when a target group is created."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets the tasks run in."
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group for the tasks."
  type        = string
}

variable "desired_count" {
  description = "How many tasks to run."
  type        = number
  default     = 1
}

variable "health_check_grace_period" {
  description = <<-EOT
    Seconds before the load balancer's health check counts against the service.

    Airflow's API server takes a while to migrate and warm up; too short a grace
    period makes a healthy deploy look like a crash loop.
  EOT
  type        = number
  default     = 180
}

variable "enable_execute_command" {
  description = <<-EOT
    Allow `aws ecs execute-command` into a running task.

    Invaluable when a pipeline misbehaves, and scripts/db.sh reaches the private
    database through it. It is also a shell inside a task that can read the
    environment's secrets: a real prod would leave it off.
  EOT
  type        = bool
  default     = false
}

variable "service_discovery_arn" {
  description = "Cloud Map service to register in, giving the service a private DNS name. Null to skip."
  type        = string
  default     = null
}

variable "load_balancer" {
  description = <<-EOT
    Load balancer attachment. Null for a service with no inbound traffic.

    The service attaches a host-header rule to a listener it does not own,
    rather than creating a listener of its own: there is one HTTPS listener per
    environment and the certificate lives with it. `rule_priority` must be
    unique across the services sharing that listener.
  EOT
  type = object({
    https_listener_arn   = string
    host_header          = string
    rule_priority        = number
    container_name       = string
    container_port       = number
    health_check_path    = optional(string, "/")
    health_check_matcher = optional(string, "200")
  })
  default = null
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
