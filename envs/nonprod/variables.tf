# Variables for one environment root. Identical in both environments: the
# difference between nonprod and prod is entirely in terraform.tfvars.

variable "aws_region" {
  description = "AWS region."
  type        = string
  default     = "ap-southeast-2"
}

variable "github_owner" {
  description = "GitHub organization owning the repositories and the GHCR images."
  type        = string
  default     = "il-demo-datvt"
}

variable "image_tag" {
  description = "Tag the services start on. Deploys then pin exact commits; Terraform does not fight them."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR for this environment's VPC."
  type        = string
}

variable "allowed_ingress_cidrs" {
  description = <<-EOT
    Networks allowed to reach the Airflow and Metabase UIs.

    No longer the only access control. TLS terminates at the load balancer,
    port 80 only redirects, Airflow has real accounts with roles and Metabase
    has its own login -- so `0.0.0.0/0` is a deliberate choice here, not a gap.
    Narrow it anyway if every operator has a static address; it is defence in
    depth, just not the only defence.
  EOT
  type        = list(string)
}

variable "allow_destructive_operations" {
  description = "Whether this environment may be destroyed and rebuilt. True in nonprod only."
  type        = bool
  default     = false
}

variable "enable_execute_command" {
  description = "Allow a shell into running tasks. Nonprod only."
  type        = bool
  default     = false
}

variable "container_insights" {
  description = "ECS Container Insights."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "CloudWatch log retention."
  type        = number
  default     = 14
}

variable "cpu_architecture" {
  description = <<-EOT
    ARM64 or X86_64 for every task in this environment.

    X86_64, matching what CI actually builds. ARM64 Fargate is around 20%
    cheaper and is the better end state, but the pipeline and dbt repositories
    build amd64 only: a GitHub-hosted runner is amd64, and producing arm64 there
    means QEMU emulation, which is slow for images that compile Python wheels.

    The mismatch does not degrade, it stops the platform dead: an ARM64 task
    definition pulling an amd64 image dies at start with
    `exec /bin/bash: exec format error`, before a single application log line,
    and the task looks like a crash loop with nothing in it to read.

    To move to ARM64, add `platforms: linux/arm64` to the build steps in
    data-platform-pipelines and data-platform-dbt first, then change this.
  EOT
  type        = string
  default     = "X86_64"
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
  description = "Multi-AZ RDS."
  type        = bool
  default     = false
}

variable "database_backup_retention_days" {
  description = "Backup retention."
  type        = number
  default     = 7
}

# --- Snowflake ----------------------------------------------------------------

variable "snowflake_organization_name" {
  description = "Snowflake organization name, the first half of the account identifier."
  type        = string
}

variable "snowflake_account_name" {
  description = "Snowflake account name, the second half of the account identifier."
  type        = string
}

variable "snowflake_terraform_user" {
  description = "Snowflake user Terraform connects as. Needs ACCOUNTADMIN to create roles and warehouses."
  type        = string
  default     = "SVC_TERRAFORM"
}

variable "snowflake_terraform_role" {
  description = "Role Terraform uses."
  type        = string
  default     = "ACCOUNTADMIN"
}

variable "snowflake_private_key_path" {
  description = <<-EOT
    Path to the PKCS#8 private key for the Terraform service user.

    A path rather than the key itself: passing the key as a variable would put
    it in the plan output and, in CI, in the job log of anybody who turns on
    debug logging. The workflow writes it to a file from a secret and deletes it
    afterwards.
  EOT
  type        = string
  default     = "./snowflake_terraform_key.p8"
}

variable "snowflake_dlt_public_key" {
  description = "PEM body of the dlt service user's public key, no header lines and no newlines."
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
  description = "Snowflake users the resource monitor notifies. They need verified email addresses."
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
  description = "Memory in MiB for an ingestion task."
  type        = string
  default     = "2048"
}

variable "dbt_cpu" {
  description = "CPU units for the dbt runner."
  type        = string
  default     = "1024"
}

variable "dbt_memory" {
  description = "Memory in MiB for the dbt runner."
  type        = string
  default     = "2048"
}

variable "dbt_threads" {
  description = "dbt threads."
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
  description = "CPU units for the scheduler, DAG processor and triggerer."
  type        = string
  default     = "1024"
}

variable "airflow_core_memory" {
  description = "Memory in MiB for the core task."
  type        = string
  default     = "2048"
}

variable "airflow_parallelism" {
  description = "How many ECS tasks Airflow may run at once."
  type        = number
  default     = 8
}

variable "metabase_image" {
  description = "Metabase image, pinned."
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
  description = "Maximum JVM heap, which must leave headroom below the task's memory."
  type        = number
  default     = 1400
}

# --- alerting -----------------------------------------------------------------

variable "discord_webhook_url" {
  description = "Discord webhook the alarm forwarder posts to. Supplied from a CI secret, not committed."
  type        = string
  default     = "replace-me"
  sensitive   = true
}

variable "alarm_email_subscriptions" {
  description = "Addresses also subscribed to the alarm topic, as a channel independent of Discord."
  type        = list(string)
  default     = []
}

# --- CI/CD ----------------------------------------------------------------------

variable "github_oidc_provider_arn" {
  description = "ARN of the account's GitHub OIDC provider, from bootstrap's output."
  type        = string
}

variable "deploy_branches" {
  description = "Branches allowed to deploy to this environment."
  type        = list(string)
}

variable "allow_pull_request_deploys" {
  description = "Allow a pull request job bound to this GitHub Environment to assume the deploy role."
  type        = bool
  default     = false
}

variable "state_bucket_arn" {
  description = "Terraform state bucket, from bootstrap's output."
  type        = string
  default     = null
}

# --- cost control ------------------------------------------------------------------

variable "enable_scale_schedule" {
  description = "Idle the always-on services out of hours."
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

# --- public hostnames and TLS -----------------------------------------------

variable "certificate_domain" {
  description = "Domain the UI certificate is issued for, normally a wildcard."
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
