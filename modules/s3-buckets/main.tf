# The environment's buckets.
#
#   dlt-staging     Parquet dlt writes for Snowflake to COPY from. Loading via
#                   a stage is far cheaper than row-wise inserts, and the files
#                   are disposable once loaded.
#   dbt-artifacts   the deployed manifest, so a pull request's slim build can
#                   defer to what is actually deployed, plus the docs site.
#   airflow         the DAG bundle and Airflow's remote task logs, which must
#                   outlive the Fargate task that wrote them.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

locals {
  buckets = {
    dlt-staging = {
      # Staged Parquet is rubbish the moment Snowflake has copied it.
      expiration_days   = 14
      versioning        = false
      abort_uploads_day = 3
    }
    dbt-artifacts = {
      expiration_days   = 0
      versioning        = true
      abort_uploads_day = 7
    }
    airflow = {
      # A task log is worth keeping long enough to explain a failure, and no
      # longer.
      expiration_days   = 90
      versioning        = true
      abort_uploads_day = 7
    }
  }
}

resource "aws_s3_bucket" "this" {
  for_each = local.buckets

  bucket        = "${var.name_prefix}-data-platform-${each.key}"
  force_destroy = var.force_destroy

  tags = merge(var.tags, { Name = "${var.name_prefix}-data-platform-${each.key}" })
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = aws_s3_bucket.this

  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = { for name, config in local.buckets : name => config if config.versioning }

  bucket = aws_s3_bucket.this[each.key].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = local.buckets

  bucket = aws_s3_bucket.this[each.key].id

  # An interrupted multipart upload is billed until it is aborted, and nothing
  # aborts it automatically.
  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = each.value.abort_uploads_day
    }
  }

  dynamic "rule" {
    for_each = each.value.expiration_days > 0 ? [each.value.expiration_days] : []

    content {
      id     = "expire-objects"
      status = "Enabled"

      filter {}

      expiration {
        days = rule.value
      }
    }
  }

  dynamic "rule" {
    for_each = each.value.versioning ? [1] : []

    content {
      id     = "expire-old-versions"
      status = "Enabled"

      filter {}

      noncurrent_version_expiration {
        noncurrent_days = 30
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

# Nothing in this platform has a reason to speak plain HTTP to S3, and a bucket
# policy is the only place that can be enforced.
resource "aws_s3_bucket_policy" "tls_only" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          each.value.arn,
          "${each.value.arn}/*",
        ]
        Condition = {
          Bool = { "aws:SecureTransport" = "false" }
        }
      },
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.this]
}
