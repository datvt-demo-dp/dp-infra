# One Snowflake environment: a database, its schemas, three warehouses, four
# roles and three service users.
#
# Separation is by database and role inside one account, not by account. Two
# accounts would be a stronger boundary and would need two trials, two sets of
# credentials and two storage integrations; one account with `NONPROD` and
# `PROD` databases, distinct warehouses and roles that cannot see each other's
# data is the boundary that actually gets exercised here.
#
# Every service user authenticates with a key pair. Snowflake has been phasing
# out single-factor password authentication for service users, and a password
# in Secrets Manager is in any case a secret that can be replayed; a key pair
# means the private half never leaves the task that uses it.

terraform {
  required_version = ">= 1.9"
  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.0"
    }
  }
}

locals {
  database = upper(var.environment)
  prefix   = upper(var.environment)

  # LANDING is append-only and holds every version of every row, so it is the
  # one schema whose time travel is worth paying for -- it is the only copy of
  # the change log outside Postgres's WAL.
  schemas = {
    LANDING = {
      comment   = "Append-only landing zone. Written by dlt; never updated."
      retention = var.landing_retention_days
      transient = false
    }
    RAW_HISTORY = {
      comment   = "Type 2 history derived from the CDC log. Rebuildable from LANDING."
      retention = 1
      transient = false
    }
    SNAPSHOTS = {
      comment   = "dbt snapshots of the polled advertising API. NOT rebuildable."
      retention = var.landing_retention_days
      transient = false
    }
    STAGING = {
      comment   = "Cleaned views over LANDING."
      retention = 0
      transient = true
    }
    INTERMEDIATE = {
      comment   = "Ephemeral models materialise nothing, but dbt still needs the schema."
      retention = 0
      transient = true
    }
    MARTS = {
      comment   = "Dimensions, facts and the retention and marketing marts."
      retention = 1
      transient = false
    }
    DBT_TEST_FAILURES = {
      comment   = "Rows that failed a dbt test, kept so a failure can be read rather than guessed at."
      retention = 0
      transient = true
    }
  }

  # LOADING is sized for dlt's COPY, TRANSFORMING for dbt, REPORTING for
  # Metabase. Separate warehouses so a dashboard cannot queue behind a load,
  # and -- more usefully -- so the credit bill says which of the three spent it.
  warehouses = {
    LOADING = {
      size            = var.loading_warehouse_size
      auto_suspend    = 60
      comment         = "dlt loads into LANDING."
      statement_limit = 3600
    }
    TRANSFORMING = {
      size            = var.transforming_warehouse_size
      auto_suspend    = 60
      comment         = "dbt builds and tests."
      statement_limit = 3600
    }
    REPORTING = {
      size            = var.reporting_warehouse_size
      auto_suspend    = 60
      comment         = "Metabase queries the marts."
      statement_limit = 600
    }
  }

  # Schemas dbt writes to. LANDING is not among them: dbt reads the landing
  # zone and must never be able to change it, which is the whole basis of
  # "the warehouse can be rebuilt from LANDING".
  dbt_writable_schemas = [
    "RAW_HISTORY",
    "SNAPSHOTS",
    "STAGING",
    "INTERMEDIATE",
    "MARTS",
    "DBT_TEST_FAILURES",
  ]
}

resource "snowflake_database" "this" {
  name                           = local.database
  comment                        = "Data platform ${var.environment}"
  data_retention_time_in_days    = 1
  drop_public_schema_on_creation = true
}

resource "snowflake_schema" "this" {
  for_each = local.schemas

  database                    = snowflake_database.this.name
  name                        = each.key
  comment                     = each.value.comment
  is_transient                = each.value.transient
  data_retention_time_in_days = each.value.retention

  # A dropped schema with managed access would take its grants with it; without
  # it, a role granted on "all tables in schema" keeps working as dbt rebuilds.
  with_managed_access = false
}

# Caps what this environment can spend. Without one, a runaway backfill or a
# dashboard with no filter can spend a trial's entire credit allowance in an
# afternoon, and the first anyone knows of it is the warehouse refusing to run.
resource "snowflake_resource_monitor" "this" {
  name            = "${local.prefix}_MONITOR"
  credit_quota    = var.monthly_credit_quota
  frequency       = "MONTHLY"
  start_timestamp = "IMMEDIATELY"

  # Warn, then throttle new queries, then stop everything. The notify-only
  # triggers come first so there is a chance to react before anything breaks.
  notify_triggers = [60, 80]

  suspend_trigger           = 95
  suspend_immediate_trigger = 100

  notify_users = var.notify_users
}

resource "snowflake_warehouse" "this" {
  for_each = local.warehouses

  name           = "${local.prefix}_${each.key}_WH"
  warehouse_size = each.value.size
  comment        = each.value.comment

  # Auto-suspend at the Snowflake minimum: these warehouses are idle most of
  # the day, and a credit is billed per second after the first minute.
  auto_suspend        = each.value.auto_suspend
  auto_resume         = true
  initially_suspended = true

  # No multi-cluster settings. `max_cluster_count`, `min_cluster_count` and
  # `scaling_policy` are Enterprise-edition properties -- Standard rejects them
  # outright with "feature 'MULTI_CLUSTER_WAREHOUSES' not enabled" -- and they
  # were pinned to a single cluster here regardless, so stating them bought
  # nothing and cost portability across editions.

  # A query that has run for an hour is not going to finish; it is a mistake
  # burning credits.
  statement_timeout_in_seconds        = each.value.statement_limit
  statement_queued_timeout_in_seconds = 300

  resource_monitor = snowflake_resource_monitor.this.name
}

# --- roles ------------------------------------------------------------------

resource "snowflake_account_role" "loader" {
  name    = "${local.prefix}_LOADER"
  comment = "dlt: writes the landing zone, reads nothing else"
}

resource "snowflake_account_role" "transformer" {
  name    = "${local.prefix}_TRANSFORMER"
  comment = "dbt: reads LANDING, owns everything downstream of it"
}

resource "snowflake_account_role" "reporter" {
  name    = "${local.prefix}_REPORTER"
  comment = "Metabase: reads the marts and nothing else"
}

resource "snowflake_account_role" "admin" {
  name    = "${local.prefix}_ADMIN"
  comment = "Holds the three service roles; granted to SYSADMIN"
}

# --- grants: loader ---------------------------------------------------------

resource "snowflake_grant_privileges_to_account_role" "loader_database" {
  account_role_name = snowflake_account_role.loader.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.this.name
  }
}

# `CREATE TABLE` as well as `USAGE`: dlt creates the landing tables itself and
# adds columns to them as the source's schema evolves. That is the point of
# `columns: evolve` in the schema contract, and it cannot work read-only.
resource "snowflake_grant_privileges_to_account_role" "loader_landing" {
  account_role_name = snowflake_account_role.loader.name
  privileges = [
    "USAGE",
    "CREATE TABLE",
    "CREATE VIEW",
    "CREATE STAGE",
    "CREATE FILE FORMAT",
  ]

  on_schema {
    schema_name = "\"${snowflake_database.this.name}\".\"LANDING\""
  }

  depends_on = [snowflake_schema.this]
}

# `DELETE` is deliberately absent. The landing zone is append-only, and the
# role that writes it should not be able to make it otherwise.
resource "snowflake_grant_privileges_to_account_role" "loader_landing_tables" {
  account_role_name = snowflake_account_role.loader.name
  privileges        = ["SELECT", "INSERT"]

  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = "\"${snowflake_database.this.name}\".\"LANDING\""
    }
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "loader_landing_existing_tables" {
  account_role_name = snowflake_account_role.loader.name
  privileges        = ["SELECT", "INSERT"]

  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = "\"${snowflake_database.this.name}\".\"LANDING\""
    }
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "loader_warehouse" {
  account_role_name = snowflake_account_role.loader.name
  privileges        = ["USAGE", "OPERATE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.this["LOADING"].name
  }
}

# --- grants: transformer ----------------------------------------------------

# `CREATE SCHEMA` so slim CI can build into a throwaway `DBT_PR_<n>` schema,
# which the PR-close workflow then drops.
resource "snowflake_grant_privileges_to_account_role" "transformer_database" {
  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["USAGE", "CREATE SCHEMA"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.this.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "transformer_landing_read" {
  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = "\"${snowflake_database.this.name}\".\"LANDING\""
  }

  depends_on = [snowflake_schema.this]
}

# Read-only on the landing zone, present and future. dbt must never be able to
# write there: that is what makes "the warehouse can be rebuilt from LANDING"
# true rather than aspirational.
resource "snowflake_grant_privileges_to_account_role" "transformer_landing_tables" {
  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["SELECT", "REFERENCES"]

  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = "\"${snowflake_database.this.name}\".\"LANDING\""
    }
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "transformer_future_landing_tables" {
  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["SELECT", "REFERENCES"]

  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = "\"${snowflake_database.this.name}\".\"LANDING\""
    }
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "transformer_schemas" {
  for_each = toset(local.dbt_writable_schemas)

  account_role_name = snowflake_account_role.transformer.name
  privileges = [
    "USAGE",
    "CREATE TABLE",
    "CREATE VIEW",
    "CREATE DYNAMIC TABLE",
    "CREATE STAGE",
    "CREATE FILE FORMAT",
    "CREATE FUNCTION",
    "CREATE PROCEDURE",
  ]

  on_schema {
    schema_name = "\"${snowflake_database.this.name}\".\"${each.key}\""
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "transformer_warehouse" {
  account_role_name = snowflake_account_role.transformer.name
  privileges        = ["USAGE", "OPERATE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.this["TRANSFORMING"].name
  }
}

# --- grants: reporter -------------------------------------------------------

resource "snowflake_grant_privileges_to_account_role" "reporter_database" {
  account_role_name = snowflake_account_role.reporter.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.this.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "reporter_marts" {
  account_role_name = snowflake_account_role.reporter.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = "\"${snowflake_database.this.name}\".\"MARTS\""
  }

  depends_on = [snowflake_schema.this]
}

# MARTS only. Metabase has no business reading the landing zone, and a BI tool
# pointed at raw CDC rows is how a dashboard ends up reporting deleted users.
resource "snowflake_grant_privileges_to_account_role" "reporter_mart_tables" {
  for_each = toset(["TABLES", "VIEWS"])

  account_role_name = snowflake_account_role.reporter.name
  privileges        = ["SELECT"]

  on_schema_object {
    all {
      object_type_plural = each.key
      in_schema          = "\"${snowflake_database.this.name}\".\"MARTS\""
    }
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "reporter_future_mart_tables" {
  for_each = toset(["TABLES", "VIEWS"])

  account_role_name = snowflake_account_role.reporter.name
  privileges        = ["SELECT"]

  on_schema_object {
    future {
      object_type_plural = each.key
      in_schema          = "\"${snowflake_database.this.name}\".\"MARTS\""
    }
  }

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "reporter_warehouse" {
  account_role_name = snowflake_account_role.reporter.name
  privileges        = ["USAGE", "OPERATE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.this["REPORTING"].name
  }
}

# --- role hierarchy ---------------------------------------------------------

resource "snowflake_grant_account_role" "loader_to_admin" {
  role_name        = snowflake_account_role.loader.name
  parent_role_name = snowflake_account_role.admin.name
}

resource "snowflake_grant_account_role" "transformer_to_admin" {
  role_name        = snowflake_account_role.transformer.name
  parent_role_name = snowflake_account_role.admin.name
}

resource "snowflake_grant_account_role" "reporter_to_admin" {
  role_name        = snowflake_account_role.reporter.name
  parent_role_name = snowflake_account_role.admin.name
}

# So a human with SYSADMIN can see and manage the environment without being
# granted each service role by hand.
resource "snowflake_grant_account_role" "admin_to_sysadmin" {
  role_name        = snowflake_account_role.admin.name
  parent_role_name = "SYSADMIN"
}

# --- service users ----------------------------------------------------------
#
# `snowflake_service_user`, not `snowflake_user`: a service user cannot have a
# password at all and cannot log into the UI, so there is nothing to phish and
# nothing to leave set to a default.

resource "snowflake_service_user" "dlt" {
  name         = "SVC_DLT_${local.prefix}"
  login_name   = "SVC_DLT_${local.prefix}"
  display_name = "dlt ingestion (${var.environment})"
  comment      = "Runs the dlt pipelines. Writes LANDING only."

  default_role      = snowflake_account_role.loader.name
  default_warehouse = snowflake_warehouse.this["LOADING"].name
  default_namespace = "${snowflake_database.this.name}.LANDING"

  rsa_public_key = var.dlt_public_key

  # Snowflake's default is to let a user activate any role granted to it in a
  # session. A loader that can switch to a role it was never meant to use is
  # not a loader with a narrow grant.
  default_secondary_roles_option = "NONE"
}

resource "snowflake_service_user" "dbt" {
  name         = "SVC_DBT_${local.prefix}"
  login_name   = "SVC_DBT_${local.prefix}"
  display_name = "dbt transformations (${var.environment})"
  comment      = "Runs dbt. Reads LANDING, owns everything downstream."

  default_role      = snowflake_account_role.transformer.name
  default_warehouse = snowflake_warehouse.this["TRANSFORMING"].name
  default_namespace = "${snowflake_database.this.name}.MARTS"

  rsa_public_key = var.dbt_public_key

  default_secondary_roles_option = "NONE"
}

resource "snowflake_service_user" "metabase" {
  name         = "SVC_METABASE_${local.prefix}"
  login_name   = "SVC_METABASE_${local.prefix}"
  display_name = "Metabase (${var.environment})"
  comment      = "Reads the marts for the BI layer."

  default_role      = snowflake_account_role.reporter.name
  default_warehouse = snowflake_warehouse.this["REPORTING"].name
  default_namespace = "${snowflake_database.this.name}.MARTS"

  rsa_public_key = var.metabase_public_key

  default_secondary_roles_option = "NONE"
}

resource "snowflake_grant_account_role" "dlt" {
  role_name = snowflake_account_role.loader.name
  user_name = snowflake_service_user.dlt.name
}

resource "snowflake_grant_account_role" "dbt" {
  role_name = snowflake_account_role.transformer.name
  user_name = snowflake_service_user.dbt.name
}

resource "snowflake_grant_account_role" "metabase" {
  role_name = snowflake_account_role.reporter.name
  user_name = snowflake_service_user.metabase.name
}

# --- external stage for dlt's staged loads ----------------------------------
#
# dlt writes Parquet to S3 and Snowflake COPYs from it. Loading through a stage
# rather than row-wise inserts is both far faster and far cheaper, and the
# storage integration is what lets Snowflake read the bucket without an access
# key existing anywhere.

# The named stage is what connects the two halves. Without it, dlt's Snowflake
# destination builds a COPY with inline credentials -- which means an access key
# has to exist and be handed to the task. With it, the COPY names this stage,
# the stage names the storage integration, and the integration is trusted by the
# bucket's IAM role. No key exists anywhere in that chain.
resource "snowflake_stage_external_s3" "dlt" {
  count = var.storage_integration_name == null ? 0 : 1

  name     = "DLT_STAGE"
  database = snowflake_database.this.name
  schema   = "LANDING"
  url      = var.storage_integration_location
  comment  = "Where dlt stages Parquet for COPY"

  storage_integration = var.storage_integration_name

  depends_on = [snowflake_schema.this]
}

resource "snowflake_grant_privileges_to_account_role" "loader_stage" {
  count = var.storage_integration_name == null ? 0 : 1

  account_role_name = snowflake_account_role.loader.name
  privileges        = ["USAGE", "READ", "WRITE"]

  on_schema_object {
    object_type = "STAGE"
    object_name = "\"${snowflake_database.this.name}\".\"LANDING\".\"DLT_STAGE\""
  }

  depends_on = [snowflake_stage_external_s3.dlt]
}

resource "snowflake_grant_privileges_to_account_role" "loader_integration" {
  count = var.storage_integration_name == null ? 0 : 1

  account_role_name = snowflake_account_role.loader.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "INTEGRATION"
    object_name = var.storage_integration_name
  }
}
