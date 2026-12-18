variable "name_prefix" {
  description = "Prefix for every resource name, normally the environment."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets for the DB subnet group."
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group allowing Postgres from the Fargate services."
  type        = string
}

variable "engine_version" {
  description = <<-EOT
    Postgres version. 15 or later is needed to replicate a whole schema without
    naming the tables; this platform names them, so 16 is simply the current
    well-supported release.

    **Major version only, deliberately.** RDS retires minor versions, and a
    retired one does not degrade -- `CreateDBInstance` fails outright with
    "Cannot find version 16.10 for postgres", so a pinned minor is a dated fuse
    rather than a stable pin. Given a major, RDS picks the current minor and the
    provider prefix-matches it, so no permanent diff appears.

    Pinning a minor would also have contradicted `auto_minor_version_upgrade =
    true` below: RDS moves the minor anyway, and Terraform then wants to move it
    back on every plan.

    Pin a minor only to hold a version back for a known incompatibility, and
    then also set `auto_minor_version_upgrade = false`, or the two fight.
  EOT
  type        = string
  default     = "16"
}

variable "engine_major_version" {
  description = "Major version, for the parameter group family."
  type        = string
  default     = "16"
}

variable "instance_class" {
  description = "Instance class. db.t4g.micro is the cheapest that supports gp3."
  type        = string
  default     = "db.t4g.micro"
}

variable "allocated_storage" {
  description = "Storage in GiB."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Upper bound for storage autoscaling."
  type        = number
  default     = 100
}

variable "master_username" {
  description = "Master user. Must not be a Postgres reserved name."
  type        = string
  default     = "dbadmin"
}

variable "multi_az" {
  description = "Multi-AZ. Doubles the cost; off in nonprod."
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Automated backup retention in days."
  type        = number
  default     = 7
}

variable "deletion_protection" {
  description = "Blocks deletion and keeps a final snapshot. On in prod."
  type        = bool
  default     = false
}

variable "apply_immediately" {
  description = "Apply changes without waiting for the maintenance window."
  type        = bool
  default     = false
}

variable "performance_insights_enabled" {
  description = "Performance Insights. Free for 7 days of retention."
  type        = bool
  default     = true
}

variable "secret_recovery_window_days" {
  description = <<-EOT
    Days Secrets Manager keeps a deleted secret. 0 deletes it at once, which a
    demo environment needs: a non-zero window means the name stays reserved and
    a rebuild fails.
  EOT
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
