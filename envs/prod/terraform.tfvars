# prod.
#
# Differs from nonprod in exactly the ways that matter and no others:
# protections on, no shell into a running task, backups kept, nothing idled on a
# schedule, and only `main` may deploy. The platform itself is identical, which
# is what makes nonprod a useful rehearsal.

image_tag = "prod"

vpc_cidr = "10.20.0.0/16"

# Narrow this. Prod's UIs have no TLS and no authentication either.
allowed_ingress_cidrs = ["0.0.0.0/0"]

# Buckets refuse to empty themselves, RDS keeps a final snapshot, deletion
# protection is on, and secrets keep a 7-day recovery window.
allow_destructive_operations = false

# No shell into a running prod task: it can read every secret in the
# environment, and an audit trail of "somebody exec'd in" is not an explanation.
enable_execute_command = false

container_insights = true
log_retention_days = 30

database_instance_class    = "db.t4g.small"
database_allocated_storage = 50
# Multi-AZ doubles the RDS bill. Left off here because this is a demo platform;
# a real prod would turn it on, and this is the one line to change.
database_multi_az              = false
database_backup_retention_days = 7

snowflake_organization_name = ""
snowflake_account_name      = ""

snowflake_dlt_public_key      = ""
snowflake_dbt_public_key      = ""
snowflake_metabase_public_key = ""

snowflake_warehouse_size       = "XSMALL"
snowflake_monthly_credit_quota = 70

# Only `main`, and nothing on a pull request may ever hold prod credentials.
deploy_branches            = ["main"]
allow_pull_request_deploys = false

github_oidc_provider_arn = ""
state_bucket_arn         = ""

# Never in prod: a scheduler that is off cannot catch up a missed run.
enable_scale_schedule = false

dbt_threads         = 12
airflow_parallelism = 12

# --- public access ----------------------------------------------------------
#
# Open to the internet, deliberately. Until now this list was the entire access
# control, because the load balancer served plain HTTP and Airflow ran
# SimpleAuthManager with every user an admin. Both of those are gone: TLS
# terminates at the load balancer with a certificate for `*.datvt.me`, port 80
# only redirects, and Airflow has real accounts with roles. The IP allow-list
# was never real security -- it was a stand-in for the authentication that now
# exists -- and a dynamic address made it unworkable besides.
certificate_domain  = "*.datvt.me"
airflow_hostname    = "airflow.datvt.me"
metabase_hostname   = "metabase.datvt.me"
airflow_admin_email = "admin@example.com"

# GitHub's immutable OIDC subject needs these ids; see the variable.
github_ids = {
  owner = "369951446"
  repositories = {
    "data-platform-infra"     = "1499752471"
    "data-platform-pipelines" = "1499752718"
    "data-platform-dbt"       = "1499752805"
  }
}
