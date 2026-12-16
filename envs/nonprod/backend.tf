# State lives in the bucket `bootstrap` created. The bucket name contains the
# account id, so it is filled in at init time rather than committed:
#
#   terraform init -backend-config=backend.hcl
#
# `use_lockfile` replaces the DynamoDB table that used to be required: since
# Terraform 1.10 the S3 backend locks with a lock object in the bucket itself.
terraform {
  backend "s3" {
    key          = "nonprod/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
