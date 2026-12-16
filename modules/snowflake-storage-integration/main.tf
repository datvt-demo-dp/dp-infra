# Lets Snowflake read the dlt staging bucket with no access key in existence.
#
# dlt writes Parquet to S3 and Snowflake COPYs from it; the integration is what
# makes that possible without a credential. Snowflake holds an IAM user in its
# own account, and this module's role trusts that user under a fixed external
# id -- so even if the ARN leaked, nobody could assume the role without also
# being inside Snowflake's account.
#
# There is normally a chicken-and-egg problem here: the integration needs the
# role ARN, and the role's trust policy needs the integration's IAM user. It is
# avoided by *constructing* the role ARN from the account id and name rather
# than reading it from the role resource, and by setting the external id
# explicitly instead of letting Snowflake generate one. Both halves then
# converge in a single apply.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.0"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  role_name = "${var.environment}-snowflake-storage"
  role_arn  = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${local.role_name}"

  # Fixed rather than generated, so the trust policy can be written in the same
  # apply that creates the integration.
  external_id = "${upper(var.environment)}_SNOWFLAKE_S3"

  allowed_location = "s3://${var.bucket_name}/${trim(var.path_prefix, "/")}/"
}

resource "snowflake_storage_integration_aws" "this" {
  name    = "${upper(var.environment)}_S3_INTEGRATION"
  comment = "Reads dlt's staged Parquet for ${var.environment}"
  enabled = true

  storage_provider        = "S3"
  storage_aws_role_arn    = local.role_arn
  storage_aws_external_id = local.external_id

  # Scoped to one prefix of one bucket. An integration allowed on `s3://bucket/`
  # can read everything anyone ever puts there.
  storage_allowed_locations = [local.allowed_location]
}

data "aws_iam_policy_document" "assume" {
  statement {
    sid     = "SnowflakeAssume"
    actions = ["sts:AssumeRole"]

    principals {
      type = "AWS"
      # Snowflake's own IAM user, which it reports only after the integration
      # exists. Reading it from `describe_output` rather than a top-level
      # attribute is how the current resource exposes it.
      identifiers = [snowflake_storage_integration_aws.this.describe_output[0].iam_user_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = [local.external_id]
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = local.role_name
  description          = "Assumed by Snowflake to read ${var.environment}'s dlt staging prefix"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  max_session_duration = 3600

  tags = var.tags
}

# Read and delete, not write. Snowflake COPYs the files and dlt removes them;
# giving Snowflake `PutObject` would let a COPY command write into the bucket
# the platform trusts as its own staging area.
data "aws_iam_policy_document" "read_staging" {
  statement {
    sid = "ReadStagedFiles"
    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
    ]
    resources = ["arn:aws:s3:::${var.bucket_name}/${trim(var.path_prefix, "/")}/*"]
  }

  statement {
    sid       = "ListTheStagingPrefix"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:aws:s3:::${var.bucket_name}"]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["${trim(var.path_prefix, "/")}/*"]
    }
  }
}

resource "aws_iam_role_policy" "read_staging" {
  name_prefix = "read-staging-"
  role        = aws_iam_role.this.id
  policy      = data.aws_iam_policy_document.read_staging.json
}
