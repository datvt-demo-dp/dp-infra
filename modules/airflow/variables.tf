variable "environment" {
  description = "Environment name; prefixes every resource."
  type        = string
}

variable "image" {
  description = "Airflow image, from GHCR. Deploys replace it; this is the starting point."
  type        = string
}

variable "vpc_id" {
  description = "VPC the services run in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets for the services and for every task they launch."
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group for the services and the tasks they launch."
  type        = string
}

variable "ecs_cluster_arn" {
  description = "Cluster the services and pipeline tasks run in."
  type        = string
}

variable "ecs_cluster_name" {
  description = "Cluster name, passed to the DAGs so EcsRunTaskOperator can find it."
  type        = string
}

variable "execution_role_arn" {
  description = "Role the ECS agent assumes to pull images and inject secrets."
  type        = string
}

variable "registry_credentials_arn" {
  description = "Secret holding the GHCR pull credentials."
  type        = string
}

variable "log_group_name" {
  description = "CloudWatch log group for the Airflow containers."
  type        = string
}

variable "log_group_arn" {
  description = "ARN of that log group, for the task role's policy."
  type        = string
}

variable "https_listener_arn" {
  description = "HTTPS listener the API server attaches its host-header rule to."
  type        = string
}

variable "hostname" {
  description = <<-EOT
    Public hostname the Airflow UI answers on, e.g. airflow-nonprod.datvt.me.

    Airflow builds the links in its own UI and its log URLs from this. Left
    wrong, the UI loads but every deep link points at localhost. It is also the
    host header the load balancer routes on, so the two cannot drift apart.
  EOT
  type        = string
}

variable "api_service_discovery_arn" {
  description = <<-EOT
    Cloud Map service the API server registers in.

    It needs a private DNS name as well as its public listener: task runners
    report their state to the API server, and that traffic must not leave the
    VPC for the load balancer.
  EOT
  type        = string
}

variable "api_internal_host" {
  description = "The private DNS name the API server answers on, e.g. airflow-api.nonprod.data-platform.local."
  type        = string
}

variable "rule_priority" {
  description = "Priority of this service's host-header rule on the shared HTTPS listener."
  type        = number
  default     = 100
}

variable "admin_email" {
  description = "Email address for the Airflow admin account the init task creates."
  type        = string
}

variable "admin_username" {
  description = "Username for the Airflow admin account the init task creates."
  type        = string
  default     = "admin"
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

variable "database_username" {
  description = "Database user for Airflow's metadata database."
  type        = string
}

variable "database_password" {
  description = <<-EOT
    That user's password.

    Passed rather than looked up because a data source would read it into the
    plan output. It is in Terraform state either way -- RDS generated it -- so
    the runbook treats state as sensitive and rotates the password out of band.
  EOT
  type        = string
  sensitive   = true
}

variable "database_name" {
  description = "Airflow's metadata database."
  type        = string
  default     = "airflow"
}

variable "metabase_database_name" {
  description = "Metabase's application database, created by the same init task."
  type        = string
  default     = "metabase"
}

variable "logs_bucket" {
  description = "Bucket Airflow writes remote task logs to."
  type        = string
}

variable "dag_bundle_bucket" {
  description = "Bucket holding an S3 DAG bundle, when DAGs are not baked into the image."
  type        = string
  default     = null
}

variable "ingestion_task_family" {
  description = "Task definition family for the dlt ingestion task."
  type        = string
}

variable "dbt_task_family" {
  description = "Task definition family for the dbt runner."
  type        = string
}

variable "passable_role_arns" {
  description = "Task roles Airflow may hand to ECS when it starts a task."
  type        = list(string)
}

variable "fernet_key_secret_arn" {
  description = "Secret holding Airflow's Fernet key."
  type        = string
}

variable "jwt_secret_arn" {
  description = "Secret holding Airflow's API signing secret."
  type        = string
}

variable "discord_webhook_secret_arn" {
  description = "Secret holding the Discord webhook the failure callbacks post to."
  type        = string
}

variable "api_server_cpu" {
  description = "CPU units for the API server."
  type        = string
  default     = "512"
}

variable "api_server_memory" {
  description = "Memory in MiB for the API server."
  type        = string
  default     = "1024"
}

variable "core_cpu" {
  description = <<-EOT
    CPU units for the scheduler, DAG processor and triggerer together.

    1024 is the practical floor for three Airflow processes in one task; 512
    leaves the scheduler starved and its heartbeat starts missing.
  EOT
  type        = string
  default     = "1024"
}

variable "core_memory" {
  description = "Memory in MiB for the core task."
  type        = string
  default     = "2048"
}

variable "cpu_architecture" {
  description = <<-EOT
    ARM64 or X86_64. Defaults to X86_64 because that is what CI builds; an
    ARM64 task definition pulling an amd64 image fails at start with
    "exec format error". See modules/ecs-task-definition/variables.tf.
  EOT
  type        = string
  default     = "X86_64"
}

variable "parallelism" {
  description = <<-EOT
    How many task instances Airflow may run at once.

    Every DAG task is a deferred ECS task, so this bounds concurrent *ECS*
    tasks, not local processes. Low enough that a backfill cannot start fifty
    Fargate tasks and an unexpected bill.
  EOT
  type        = number
  default     = 8
}

variable "enable_execute_command" {
  description = "Allow a shell into a running task. On in nonprod, off in prod."
  type        = bool
  default     = false
}

variable "alarm_topic_arns" {
  description = "SNS topics notified when the scheduler stops running."
  type        = list(string)
  default     = []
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

variable "execution_role_name" {
  description = <<-EOT
    Name of the ECS task execution role, so this module can grant it read access
    to the secrets it creates. See the matching output on the cluster module for
    why the grant is made here rather than there.
  EOT
  type        = string
}
