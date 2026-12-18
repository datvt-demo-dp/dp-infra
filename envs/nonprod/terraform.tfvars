# nonprod.
#
# Built to be thrown away and rebuilt: buckets empty themselves, RDS skips its
# final snapshot, secrets delete at once so their names can be reused, and the
# always-on services idle overnight. Every one of those is the opposite of the
# prod setting, and each is deliberate.

image_tag = "nonprod"

vpc_cidr = "10.10.0.0/16"

# Open deliberately: the operator's address is dynamic. See the public-access
# note at the bottom of this file for why that is now acceptable.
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
snowflake_organization_name = "HJLFWEB"
snowflake_account_name      = "HO45750"

snowflake_dlt_public_key      = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA2lrXjenZ91Lif5TfEdt1W84squ6vCxiWVsG77g9jjNhuWutUiL2+ZXdoXpqEt3f9YQQKZKH9ciaU+WBCkpIjTlcL+zOdLc5pdp7G/qs/YPZLBmXR1TsvRu7t4I4I9R4wrjyCFeUfGq/S3AdP4h3iTY/NZ6Dx2FfDgMt+2vF6o2wW+re8EQYTmEjiTdMHpPjM1Lqz9Ss5cHOIIlQ7JTE0GQrFTpeYl75llctay2liaY+ms/xSl+I1gYcpMItlS3rVwsEggR5kELGUzgn0vgqYlQiCpo7IYaSistHHuj8ETDDDBPZeeFXLVicVxOJy0gHYsmRlf5Rwcv2L+ftVt/nqnQIDAQAB"
snowflake_dbt_public_key      = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAztY7Y6IJmBPwdnPSR97zyuoO5P4xf5MdwjQzoD9y52YljUm2P7scnQrIrSMzl/ApXowWAztRqZEtDFohJrn43l1HMTjTESyvH61qnkICq3JX9yt2S5Y1+zuDqllwFl02OMJP/oVB0HrSKxj3UlWG3DXDwgyAfe6iNOYuO0CL8XmqGp9repsy5Q95eHGk35g749bK/9Zjk2HGLPn3G86iEq3cDu6Fvw7aJTEiBh+UshTXZZBwtJiuIDXKHY/IqQygL86A87M021Hyob+YxLrvKYi9RfTItEOm+IRaB07jHjWbCVDPqunMUQE8+3ndeVObb9qk10xyj8ph+2C4s9bigQIDAQAB"
snowflake_metabase_public_key = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqsG4JUJ+A3W0X//6vCgyRAsxslIcpFKQhcuXW6GqW4W1VSFysCfD+ZZ30djcty9gFG9iG1XwWBuUQvTANRbLo9Dvmaij/VG5p71V6HmfIWfd4JofVJEcsoos30B2WtnwWoftgYzsEX6ppd1QADM2ktF40Sh/Pyxhqo7PkccGpqwOU7OIuXRXFNaPnzD8PRByP8Sg1bo0LlmiDDEMGQr1q08lr+uyHIi+X4pubcN9wl0zujdCrHCuLtrATqhQufmYKMyPVbkgjRa+T/uXxdzeSEwzXVfzemahapDEuCk05w3FxuPbVmVQGoOJauZm2+gvreUSCvDIaRG7mikhiOI9tQIDAQAB"

snowflake_warehouse_size       = "XSMALL"
snowflake_monthly_credit_quota = 30

# Only `nonprod` deploys here, and a pull request may assume the deploy role so
# that slim CI can read the deployed manifest.
deploy_branches            = ["nonprod"]
allow_pull_request_deploys = true

github_oidc_provider_arn = "arn:aws:iam::117889972268:oidc-provider/token.actions.githubusercontent.com"
state_bucket_arn         = "arn:aws:s3:::data-platform-tfstate-117889972268"

# Cuts this environment's cost by roughly 60%.
enable_scale_schedule = true
scale_up_cron         = "0 8 ? * MON-FRI *"
scale_down_cron       = "0 20 ? * MON-FRI *"
scale_timezone        = "Asia/Ho_Chi_Minh"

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
airflow_hostname    = "airflow-nonprod.datvt.me"
metabase_hostname   = "metabase-nonprod.datvt.me"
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
