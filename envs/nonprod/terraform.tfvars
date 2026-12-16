# nonprod.
#
# Built to be thrown away and rebuilt: buckets empty themselves, RDS skips its
# final snapshot, secrets delete at once so their names can be reused, and the
# always-on services idle overnight. Every one of those is the opposite of the
# prod setting, and each is deliberate.

image_tag = "nonprod"

vpc_cidr = "10.10.0.0/16"

# Replace with your own address before the first apply. There is no TLS and
# Airflow has no login; this list is the only thing in the way.
allowed_ingress_cidrs = ["0.0.0.0/0"]

allow_destructive_operations = true
enable_execute_command       = true
container_insights           = false
log_retention_days           = 14

database_instance_class        = "db.t4g.micro"
database_allocated_storage     = 20
database_multi_az              = false
database_backup_retention_days = 1

# Snowflake: fill these in from `scripts/make-keypair.sh`.
snowflake_organization_name = ""
snowflake_account_name      = ""

snowflake_dlt_public_key      = ""
snowflake_dbt_public_key      = ""
snowflake_metabase_public_key = ""

snowflake_warehouse_size       = "XSMALL"
snowflake_monthly_credit_quota = 30

# Only `nonprod` deploys here, and a pull request may assume the deploy role so
# that slim CI can read the deployed manifest.
deploy_branches            = ["nonprod"]
allow_pull_request_deploys = true

github_oidc_provider_arn = ""
state_bucket_arn         = ""

# Cuts this environment's cost by roughly 60%.
enable_scale_schedule = true
scale_up_cron         = "0 8 ? * MON-FRI *"
scale_down_cron       = "0 20 ? * MON-FRI *"
scale_timezone        = "Asia/Ho_Chi_Minh"
