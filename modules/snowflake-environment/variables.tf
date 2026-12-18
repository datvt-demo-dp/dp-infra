variable "environment" {
  description = "Environment name. Uppercased, it becomes the database name and every prefix."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9_]*$", var.environment))
    error_message = "environment must be lowercase alphanumeric with underscores, such as nonprod."
  }
}

variable "dlt_public_key" {
  description = <<-EOT
    PEM body of the dlt service user's RSA public key, without the BEGIN/END
    lines and without newlines.

    Snowflake takes the base64 body only. `scripts/make-keypair.sh` prints it in
    the right shape; pasting the whole PEM fails with an unhelpful error.
  EOT
  type        = string
}

variable "dbt_public_key" {
  description = "PEM body of the dbt service user's RSA public key."
  type        = string
}

variable "metabase_public_key" {
  description = "PEM body of the Metabase service user's RSA public key."
  type        = string
}

variable "loading_warehouse_size" {
  description = "Warehouse dlt loads with. XSMALL is ample for a COPY from staged Parquet."
  type        = string
  default     = "XSMALL"
}

variable "transforming_warehouse_size" {
  description = "Warehouse dbt builds with."
  type        = string
  default     = "XSMALL"
}

variable "reporting_warehouse_size" {
  description = "Warehouse Metabase queries with."
  type        = string
  default     = "XSMALL"
}

variable "monthly_credit_quota" {
  description = <<-EOT
    Credits this environment may use per month before it is suspended.

    The resource monitor warns at 60% and 80%, stops accepting new queries at
    95% and kills running ones at 100%. A demo platform with a scheduled
    backfill is exactly the sort of thing that spends a trial allowance in an
    afternoon.
  EOT
  type        = number
  default     = 50
}

variable "notify_users" {
  description = "Snowflake users notified when the resource monitor fires. They must have verified email addresses."
  type        = list(string)
  default     = []
}

variable "landing_retention_days" {
  description = <<-EOT
    Time travel for LANDING and SNAPSHOTS, in days.

    Worth paying for on these two and not on the rest: LANDING is the only copy
    of the change log outside Postgres's WAL, and SNAPSHOTS cannot be rebuilt
    from anything at all.

    Capped by the account's edition, and the cap is low: **Standard allows a
    maximum of 1 day**, Enterprise allows 90. Anything above the cap fails the
    apply with "Exceeds maximum allowable retention time", so the default here
    is the one every edition accepts. Raise it to 7 or more only on Enterprise,
    where it starts to mean something.

    This matters most for SNAPSHOTS: on Standard, one day of time travel is the
    entire safety net under the one schema that cannot be rebuilt. The real
    protection there is `CREATE DATABASE ... CLONE`, not time travel.
  EOT
  type        = number
  default     = 1

  validation {
    condition     = var.landing_retention_days >= 0 && var.landing_retention_days <= 90
    error_message = "Time travel is 0-90 days; Standard edition accepts at most 1."
  }
}

variable "storage_integration_name" {
  description = "Storage integration the loader is granted usage on, and the stage reads through. Null if staging is not used."
  type        = string
  default     = null
}

variable "storage_integration_location" {
  description = "The `s3://bucket/prefix/` the stage points at. Must be inside the integration's allowed locations."
  type        = string
  default     = null
}
