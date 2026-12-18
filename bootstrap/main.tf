# Run once per AWS account, from a laptop, before anything else.
#
# Creates the two things that cannot be created by the pipeline that depends on
# them: the bucket Terraform keeps its state in, and the OIDC provider GitHub
# Actions authenticates against. Its own state is a local file, committed
# nowhere -- there is nothing in it that another `terraform apply` could not
# recreate, and bootstrapping a state bucket into itself is a cycle.

terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Platform  = "data-platform"
      ManagedBy = "terraform"
      Component = "bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  state_bucket = "${var.state_bucket_prefix}-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket

  # Never. Losing this bucket means losing the record of what exists.
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

# Versioning is not optional here: it is the only way back from a corrupted or
# truncated state file, and a truncated state file means reconciling the real
# infrastructure by hand.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      # Long enough to recover from a mistake nobody noticed for a month.
      noncurrent_days = 90
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "state_tls_only" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_tls_only.json

  depends_on = [aws_s3_bucket_public_access_block.state]
}

# No DynamoDB table: since Terraform 1.10 the S3 backend locks with a lock file
# in the bucket itself (`use_lockfile = true`), so the table that used to be
# required here is one fewer resource to pay for and forget about.

# --- GitHub OIDC ------------------------------------------------------------

# One provider per account. Every environment's roles trust it, and the trust
# conditions in those roles -- not this resource -- are what restrict which
# repository and which branch may assume what.
resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]

  # AWS has verified this provider's certificate chain against its own trust
  # store since 2023, so the thumbprint is no longer load-bearing. It is still
  # required by the API, and this is GitHub's.
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

data "aws_iam_openid_connect_provider" "existing" {
  count = var.create_oidc_provider ? 0 : 1

  url = "https://token.actions.githubusercontent.com"
}

# --- the Terraform role ------------------------------------------------------
#
# Created here rather than per environment, because an environment's Terraform
# cannot create the role its own workflow needs to assume in order to run.

locals {
  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.existing[0].arn
}

locals {
  # GitHub's immutable subject: `repo:<owner>@<id>/<repo>@<id>`. See var.github_ids.
  terraform_repo_prefix = join("", [
    "repo:${var.github_owner}",
    var.github_ids.owner != "" ? "@${var.github_ids.owner}" : "",
    "/${var.terraform_repository}",
    lookup(var.github_ids.repositories, var.terraform_repository, "") != "" ? "@${var.github_ids.repositories[var.terraform_repository]}" : "",
  ])
}

data "aws_iam_policy_document" "terraform_assume" {
  statement {
    sid     = "GitHubOidc"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # A plan runs on pull requests; an apply only from `nonprod` and `main`.
    # The separation between the two is enforced by the GitHub Environment's
    # required reviewer, not by this policy -- which is why the apply workflow
    # names an environment and the plan workflow does not.
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "${local.terraform_repo_prefix}:ref:refs/heads/nonprod",
        "${local.terraform_repo_prefix}:ref:refs/heads/main",
        "${local.terraform_repo_prefix}:pull_request",
        "${local.terraform_repo_prefix}:environment:nonprod",
        "${local.terraform_repo_prefix}:environment:prod",
      ]
    }
  }
}

resource "aws_iam_role" "terraform" {
  name                 = "data-platform-terraform"
  description          = "Assumed by the infra repository's workflows to plan and apply"
  assume_role_policy   = data.aws_iam_policy_document.terraform_assume.json
  max_session_duration = 3600
}

# Terraform genuinely creates and destroys most of an account, so a narrow
# policy here would be a fiction maintained by hand. PowerUserAccess plus a
# scoped IAM grant is the honest shape: it can build the platform, it can manage
# the platform's own roles, and it cannot grant itself more than it has.
resource "aws_iam_role_policy_attachment" "terraform_power_user" {
  role       = aws_iam_role.terraform.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

data "aws_iam_policy_document" "terraform_iam" {
  statement {
    sid = "ManagePlatformRoles"
    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:ListRoles",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:PassRole",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:UpdateAssumeRolePolicy",
      "iam:ListInstanceProfilesForRole",
      "iam:CreateServiceLinkedRole",
      "iam:GetOpenIDConnectProvider",
    ]
    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/nonprod-*",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/prod-*",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/*",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/*",
    ]
  }

  # Without this the role could delete the bucket holding its own state, or
  # rewrite the policy protecting it.
  statement {
    sid    = "ProtectTheStateBucket"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket",
      "s3:PutBucketPolicy",
      "s3:DeleteBucketPolicy",
      "s3:PutBucketVersioning",
    ]
    resources = [aws_s3_bucket.state.arn]
  }

  # It must not be able to promote itself.
  statement {
    sid    = "NoSelfEscalation"
    effect = "Deny"
    actions = [
      "iam:AttachUserPolicy",
      "iam:PutUserPolicy",
      "iam:CreateUser",
      "iam:CreateAccessKey",
      "iam:DeleteOpenIDConnectProvider",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "terraform_iam" {
  name_prefix = "iam-"
  role        = aws_iam_role.terraform.id
  policy      = data.aws_iam_policy_document.terraform_iam.json
}
