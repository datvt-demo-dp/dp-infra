variable "environment" {
  description = "Environment name. Prefixes every AWS resource and becomes the Snowflake database when uppercased."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*$", var.environment))
    error_message = "environment must be lowercase alphanumeric, such as nonprod or prod."
  }
}

variable "github_owner" {
  description = "GitHub organization owning the repositories and the GHCR images."
  type        = string
}

variable "image_tag" {
  description = <<-EOT
    Tag the services start on.

    `nonprod` and `prod` are moving tags the CI pipeline keeps pointing at the
    newest build for that branch. Terraform sets the initial image and then
    stops caring: task definitions ignore `container_definitions`, so a deploy
    pins an exact `sha-<commit>` without Terraform rolling it back.
  EOT
  type        = string
}

variable "simulators_owner" {
  description = <<-EOT
    GitHub account publishing the simulated-source images.

    Separate from `github_owner` because the simulated sources are a separate
    public repository under a personal account, not part of the platform. They
    also move on their own schedule: a change to a fake ad platform is not a
    platform release.
  EOT
  type        = string
  default     = "vuthanhdatt"
}

variable "simulators_image_tag" {
  description = "Tag the simulated-source images start on."
  type        = string
  default     = "latest"
}

variable "enable_simulators" {
  description = <<-EOT
    Create the mock advertising API and the application-database seeder.

    On, this environment has data to ingest. Off, it expects real sources, and
    nothing else about it changes -- which is the point of having the flag
    rather than a dozen resources mixed in with the platform's own.
  EOT
  type        = bool
  default     = true
}

variable "vpc_cidr" {
  description = "CIDR for the VPC. Different per environment so they could be peered later."
  type        = string
}

variable "allowed_ingress_cidrs" {
  description = <<-EOT
    Networks allowed to reach the Airflow and Metabase UIs.

    No longer the only access control: TLS terminates at the load balancer and
    both UIs have real logins. Open here is a choice, not an oversight.
  EOT
  type        = list(string)
}

variable "allow_destructive_operations" {
  description = <<-EOT
    Whether this environment may be destroyed and rebuilt.

    True in nonprod: buckets empty themselves, RDS skips its final snapshot,
    secrets delete immediately so a rebuild can reuse their names. False in
    prod, where each of those protections is the point.
  EOT
  type        = bool
  default     = false
}

variable "enable_execute_command" {
  description = "Allow `aws ecs execute-command` into running tasks. On in nonprod only."
  type        = bool
  default     = false
}

variable "cpu_architecture" {
  description = <<-EOT
    ARM64 or X86_64 for every task. ARM64 is about 20% cheaper, but it has to
    match what CI builds: see modules/ecs-task-definition/variables.tf.
  EOT
  type        = string
  default     = "X86_64"
}

variable "container_insights" {
  description = "ECS Container Insights. Billed per metric."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "CloudWatch retention for task logs."
  type        = number
  default     = 14
}

# --- database ---------------------------------------------------------------

variable "database_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t4g.micro"
}

variable "database_allocated_storage" {
  description = "RDS storage in GiB."
  type        = number
  default     = 20
}

variable "database_multi_az" {
  description = "Multi-AZ RDS. Doubles the cost."
  type        = bool
  default     = false
}

variable "database_backup_retention_days" {
  description = "Automated backup retention."
  type        = number
  default     = 7
}

# --- Snowflake ----------------------------------------------------------------

variable "snowflake_account" {
  description = "Snowflake account identifier, as `orgname-account_name`."
  type        = string
}

variable "snowflake_dlt_public_key" {
  description = "PEM body of the dlt service user's public key, no header and no newlines."
  type        = string
}

variable "snowflake_dbt_public_key" {
  description = "PEM body of the dbt service user's public key."
  type        = string
}

variable "snowflake_metabase_public_key" {
  description = "PEM body of the Metabase service user's public key."
  type        = string
}

variable "snowflake_warehouse_size" {
  description = "Size for all three warehouses."
  type        = string
  default     = "XSMALL"
}

variable "snowflake_monthly_credit_quota" {
  description = "Credits this environment may spend per month before it is suspended."
  type        = number
  default     = 50
}

variable "snowflake_notify_users" {
  description = "Snowflake users the resource monitor notifies."
  type        = list(string)
  default     = []
}

# --- compute sizing -----------------------------------------------------------

variable "ingestion_cpu" {
  description = "CPU units for an ingestion task."
  type        = string
  default     = "1024"
}

variable "ingestion_memory" {
  description = <<-EOT
    Memory in MiB for an ingestion task.

    dlt's normalize step holds a batch in memory before writing Parquet, and an
    initial snapshot of a large table is the peak. 2048 is comfortable here;
    below 1024 the normalize step is where it fails.
  EOT
  type        = string
  default     = "2048"
}

variable "dbt_cpu" {
  description = "CPU units for the dbt runner."
  type        = string
  default     = "1024"
}

variable "dbt_memory" {
  description = "Memory in MiB for the dbt runner. dbt pushes the work to Snowflake and needs little."
  type        = string
  default     = "2048"
}

variable "dbt_threads" {
  description = "dbt threads. More than the warehouse can serve only queues."
  type        = number
  default     = 8
}

variable "airflow_api_cpu" {
  description = "CPU units for the Airflow API server."
  type        = string
  default     = "512"
}

variable "airflow_api_memory" {
  description = "Memory in MiB for the Airflow API server."
  type        = string
  default     = "1024"
}

variable "airflow_core_cpu" {
  description = "CPU units for the scheduler, DAG processor and triggerer together."
  type        = string
  default     = "1024"
}

variable "airflow_core_memory" {
  description = "Memory in MiB for the core task. Its three containers ran out of memory at 2048."
  type        = string
  default     = "4096"
}

variable "airflow_parallelism" {
  description = "How many ECS tasks Airflow may have running at once."
  type        = number
  default     = 8
}

variable "metabase_image" {
  description = "Metabase image. Pinned: a major upgrade migrates its database irreversibly."
  type        = string
  default     = "metabase/metabase:v0.56.6"
}

variable "metabase_cpu" {
  description = "CPU units for Metabase."
  type        = string
  default     = "1024"
}

variable "metabase_memory" {
  description = "Memory in MiB for Metabase."
  type        = string
  default     = "2048"
}

variable "metabase_jvm_heap_mb" {
  description = "Maximum JVM heap, which must leave room below `metabase_memory`."
  type        = number
  default     = 1400
}

# --- alerting -----------------------------------------------------------------

variable "discord_webhook_url" {
  description = "Discord webhook the alarm forwarder posts to. Placeholder until set out of band."
  type        = string
  default     = "replace-me"
  sensitive   = true
}

variable "alarm_email_subscriptions" {
  description = "Addresses also subscribed to the alarm topic."
  type        = list(string)
  default     = []
}

# --- CI/CD --------------------------------------------------------------------

variable "github_oidc_provider_arn" {
  description = "ARN of the account's GitHub OIDC provider, created by bootstrap."
  type        = string
}

variable "deploy_branches" {
  description = "Branches allowed to deploy to this environment. `nonprod` for nonprod, `main` for prod."
  type        = list(string)
}

variable "allow_pull_request_deploys" {
  description = "Allow a pull request job bound to this GitHub Environment to assume the deploy role. On in nonprod for slim CI."
  type        = bool
  default     = false
}

# --- cost control ---------------------------------------------------------------

variable "enable_scale_schedule" {
  description = "Idle the always-on services out of hours. On in nonprod, never in prod."
  type        = bool
  default     = false
}

variable "scale_up_cron" {
  description = "When the services start, as an AWS cron expression without the wrapper."
  type        = string
  default     = "0 8 ? * MON-FRI *"
}

variable "scale_down_cron" {
  description = "When they stop."
  type        = string
  default     = "0 20 ? * MON-FRI *"
}

variable "scale_timezone" {
  description = "Timezone for the schedule."
  type        = string
  default     = "UTC"
}

variable "tags" {
  description = "Extra tags, merged with the platform's own."
  type        = map(string)
  default     = {}
}

# --- public hostnames and TLS -----------------------------------------------

variable "certificate_domain" {
  description = <<-EOT
    Domain the UI certificate is issued for, normally a wildcard such as
    `*.example.com`.

    A wildcard is deliberate: DNS is not managed by Terraform here, so a
    wildcard means one validation record is added by hand once, rather than one
    per hostname per environment.
  EOT
  type        = string
}

variable "airflow_hostname" {
  description = "Public hostname the Airflow UI answers on."
  type        = string
}

variable "metabase_hostname" {
  description = "Public hostname Metabase answers on."
  type        = string
}

variable "airflow_admin_email" {
  description = "Email address for the Airflow admin account created at init."
  type        = string
}

variable "github_ids" {
  description = <<-EOT
    Numeric GitHub IDs for the owner and each repository.

    GitHub now issues OIDC tokens whose subject is immutable:
    `repo:<owner>@<owner id>/<repo>@<repo id>:...`, not `repo:<owner>/<repo>:...`.
    A trust policy written with plain names never matches such a token, and AWS
    only says "Not authorized to perform sts:AssumeRoleWithWebIdentity". Look the
    ids up with `gh api repos/<owner>/<repo> --jq .id` and
    `gh api orgs/<owner> --jq .id`. Leave a repository out and its subject keeps
    the plain-name form, for a repository still on the older format.
  EOT
  type = object({
    owner        = optional(string, "")
    repositories = optional(map(string), {})
  })
  default = {}
}

variable "appdb_tables" {
  description = "Application-database tables to replicate."
  type        = list(string)
  default     = ["users", "subscriptions", "sessions", "events"]
}

variable "dbt_as_of_date" {
  description = "The date the dbt models call today. Empty means the real date; set it for a fixed dataset."
  type        = string
  default     = ""
}
