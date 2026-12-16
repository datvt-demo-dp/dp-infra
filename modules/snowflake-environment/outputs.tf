output "database" {
  description = "The environment's database."
  value       = snowflake_database.this.name
}

output "schemas" {
  description = "Schema names."
  value       = [for schema in snowflake_schema.this : schema.name]
}

output "warehouses" {
  description = "Warehouse names, keyed by purpose."
  value       = { for key, warehouse in snowflake_warehouse.this : key => warehouse.name }
}

output "roles" {
  description = "Role names, keyed by purpose."
  value = {
    loader      = snowflake_account_role.loader.name
    transformer = snowflake_account_role.transformer.name
    reporter    = snowflake_account_role.reporter.name
    admin       = snowflake_account_role.admin.name
  }
}

output "service_users" {
  description = "Service user names, keyed by purpose."
  value = {
    dlt      = snowflake_service_user.dlt.name
    dbt      = snowflake_service_user.dbt.name
    metabase = snowflake_service_user.metabase.name
  }
}

output "resource_monitor" {
  description = "The resource monitor capping this environment's credits."
  value       = snowflake_resource_monitor.this.name
}

output "dlt_stage" {
  description = "Fully qualified name of the external stage dlt COPYs through."
  value       = try("${snowflake_database.this.name}.LANDING.${snowflake_stage_external_s3.dlt[0].name}", null)
}

output "dlt_connection" {
  description = "What the dlt pipelines need in their DP_SNOWFLAKE_* variables."
  value = {
    database  = snowflake_database.this.name
    schema    = "LANDING"
    warehouse = snowflake_warehouse.this["LOADING"].name
    role      = snowflake_account_role.loader.name
    user      = snowflake_service_user.dlt.name
    stage     = try(snowflake_stage_external_s3.dlt[0].name, null)
  }
}

output "dbt_connection" {
  description = "What the dbt project needs in its DBT_SNOWFLAKE_* variables."
  value = {
    database  = snowflake_database.this.name
    schema    = "MARTS"
    warehouse = snowflake_warehouse.this["TRANSFORMING"].name
    role      = snowflake_account_role.transformer.name
    user      = snowflake_service_user.dbt.name
  }
}

output "metabase_connection" {
  description = "What the Metabase Snowflake connection needs."
  value = {
    database  = snowflake_database.this.name
    schema    = "MARTS"
    warehouse = snowflake_warehouse.this["REPORTING"].name
    role      = snowflake_account_role.reporter.name
    user      = snowflake_service_user.metabase.name
  }
}
