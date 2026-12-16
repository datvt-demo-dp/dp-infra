variable "environment" {
  description = "Environment name; prefixes every resource."
  type        = string
}

variable "image" {
  description = "Metabase image. Pinned, not `latest`: a silent major upgrade migrates the application database irreversibly."
  type        = string
  default     = "metabase/metabase:v0.56.6"
}

variable "vpc_id" {
  description = "VPC the service runs in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets for the service."
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group for the service."
  type        = string
}

variable "ecs_cluster_arn" {
  description = "Cluster to run in."
  type        = string
}

variable "execution_role_arn" {
  description = "Role the ECS agent assumes to inject the database password."
  type        = string
}

variable "log_group_name" {
  description = "CloudWatch log group."
  type        = string
}

variable "load_balancer_arn" {
  description = "Load balancer to publish behind."
  type        = string
}

variable "load_balancer_dns_name" {
  description = "The load balancer's hostname, used as Metabase's site URL."
  type        = string
}

variable "listener_port" {
  description = "Listener port for the Metabase UI."
  type        = number
  default     = 3000
}

variable "database_host" {
  description = "RDS hostname."
  type        = string
}

variable "database_port" {
  description = "RDS port."
  type        = number
  default     = 5432
}

variable "database_name" {
  description = "Metabase's application database, created by the Airflow init task."
  type        = string
  default     = "metabase"
}

variable "database_username" {
  description = "Database user for the application database."
  type        = string
}

variable "database_password" {
  description = "That user's password."
  type        = string
  sensitive   = true
}

variable "cpu" {
  description = "CPU units. Metabase is a JVM and is unhappy below 1024."
  type        = string
  default     = "1024"
}

variable "memory" {
  description = "Memory in MiB."
  type        = string
  default     = "2048"
}

variable "jvm_heap_mb" {
  description = <<-EOT
    Maximum JVM heap in MiB.

    Must leave room below `memory` for the JVM's own non-heap use, or the task
    is killed by the kernel rather than by a Java out-of-memory error, which is
    considerably harder to diagnose.
  EOT
  type        = number
  default     = 1400
}

variable "cpu_architecture" {
  description = "ARM64 or X86_64. Metabase publishes both."
  type        = string
  default     = "ARM64"
}

variable "enable_execute_command" {
  description = "Allow a shell into the running task. On in nonprod."
  type        = bool
  default     = false
}

variable "secret_recovery_window_days" {
  description = "Days Secrets Manager keeps a deleted secret."
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
