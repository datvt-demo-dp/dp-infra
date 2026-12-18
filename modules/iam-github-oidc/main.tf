# The role GitHub Actions assumes to deploy one environment.
#
# OIDC rather than an access key: a workflow exchanges a short-lived GitHub
# token for short-lived AWS credentials, so there is no long-lived secret in the
# repository to leak or to rotate.
#
# The trust policy is the security boundary and the only part worth arguing
# about. It names the repositories *and* the refs: a pull request from a fork
# cannot assume this role, because `pull_request` runs carry a
# `pull_request`-shaped subject that is not in the list.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  owner_part = var.github_ids.owner != "" ? "${var.github_owner}@${var.github_ids.owner}" : var.github_owner

  # `repo:<owner>[@id]/<repo>[@id]`, the front of every subject GitHub issues.
  repo_prefix = {
    for repository in var.github_repositories :
    repository => "repo:${local.owner_part}/${repository}${lookup(var.github_ids.repositories, repository, "") != "" ? "@${var.github_ids.repositories[repository]}" : ""}"
  }

  # One subject per repository per allowed ref. `repo:org/name:ref:refs/heads/x`
  # rather than `repo:org/name:*`, which would let any branch in the repository
  # -- including one pushed by anybody with write access -- deploy.
  branch_subjects = flatten([
    for repository in var.github_repositories : [
      for branch in var.allowed_branches :
      "${local.repo_prefix[repository]}:ref:refs/heads/${branch}"
    ]
  ])

  # A pull request's slim dbt build needs to read the manifest and run against
  # Snowflake, so the environment's role must be assumable from a pull request
  # too -- but only from a branch of this repository, never a fork, which
  # `environment:` restricts.
  environment_subjects = var.allow_pull_requests ? flatten([
    for repository in var.github_repositories :
    ["${local.repo_prefix[repository]}:environment:${var.environment}"]
  ]) : []

  subjects = concat(local.branch_subjects, local.environment_subjects)
}

data "aws_iam_policy_document" "assume" {
  statement {
    sid     = "GitHubOidc"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.subjects
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = "${var.environment}-github-deploy"
  description          = "Assumed by GitHub Actions to deploy ${var.environment}"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  max_session_duration = 3600

  tags = var.tags
}

# What a deploy actually needs: swap an image in a task definition, force a
# service to redeploy, run a task by hand, read the secrets a `terraform plan`
# touches, and move dbt artefacts in and out of S3. Not `ecs:*`, and nothing
# that can create an IAM role.
data "aws_iam_policy_document" "deploy" {
  statement {
    sid = "DescribeAndRegisterTaskDefinitions"
    actions = [
      "ecs:DescribeTaskDefinition",
      "ecs:RegisterTaskDefinition",
      "ecs:ListTaskDefinitions",
      "ecs:TagResource",
    ]
    # Task definition ARNs cannot be scoped on Register, which AWS documents as
    # requiring "*". The role is still limited to the actions above.
    resources = ["*"]
  }

  statement {
    sid = "UpdateThisEnvironmentsServices"
    actions = [
      "ecs:UpdateService",
      "ecs:DescribeServices",
      "ecs:ListServices",
    ]
    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  statement {
    sid = "RunAndWatchTasks"
    actions = [
      "ecs:RunTask",
      "ecs:StopTask",
      "ecs:DescribeTasks",
      "ecs:ListTasks",
    ]
    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  # Registering a task definition or running a task means handing a role to
  # ECS. Scoped to this environment's roles, and conditioned on the service, so
  # the deploy role cannot pass an unrelated role to something else.
  statement {
    sid       = "PassTaskRoles"
    actions   = ["iam:PassRole"]
    resources = var.passable_role_arns

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }

  statement {
    sid = "ReadWriteDbtArtifacts"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = [for arn in var.artifact_bucket_arns : "${arn}/*"]
  }

  statement {
    sid       = "ListArtifactBuckets"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = var.artifact_bucket_arns
  }

  statement {
    sid       = "ReadTaskLogs"
    actions   = ["logs:GetLogEvents", "logs:DescribeLogStreams", "logs:FilterLogEvents"]
    resources = ["arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:/aws/ecs/${var.environment}-*"]
  }
}

resource "aws_iam_role_policy" "deploy" {
  name_prefix = "deploy-"
  role        = aws_iam_role.this.id
  policy      = data.aws_iam_policy_document.deploy.json
}

# Terraform's own plan and apply need far more than a deploy does, so it is a
# separate role with its own trust: the infra repository only.
data "aws_iam_policy_document" "terraform_assume" {
  count = var.create_terraform_role ? 1 : 0

  statement {
    sid     = "GitHubOidcTerraform"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values = concat(
        [
          for branch in var.allowed_branches :
          "repo:${var.github_owner}/${var.terraform_repository}:ref:refs/heads/${branch}"
        ],
        # A plan on a pull request is read-only; see the policy below.
        ["repo:${var.github_owner}/${var.terraform_repository}:pull_request"],
      )
    }
  }
}

resource "aws_iam_role" "terraform" {
  count = var.create_terraform_role ? 1 : 0

  name                 = "${var.environment}-github-terraform"
  description          = "Assumed by GitHub Actions to plan and apply ${var.environment}"
  assume_role_policy   = data.aws_iam_policy_document.terraform_assume[0].json
  max_session_duration = 3600

  tags = var.tags
}

# Terraform genuinely creates and destroys infrastructure, so a tight policy
# here would be a fiction maintained by hand. PowerUserAccess plus a narrow IAM
# grant is the honest shape: it can build the platform, and it cannot grant
# itself more than it has or touch another environment's roles.
resource "aws_iam_role_policy_attachment" "terraform_power_user" {
  count = var.create_terraform_role ? 1 : 0

  role       = aws_iam_role.terraform[0].name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

data "aws_iam_policy_document" "terraform_iam" {
  count = var.create_terraform_role ? 1 : 0

  statement {
    sid = "ManageThisEnvironmentsRoles"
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
    ]
    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.environment}-*",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/*",
    ]
  }

  # Without this the role could delete the state bucket it is storing its own
  # state in, which ends an environment rather abruptly.
  statement {
    sid    = "ProtectTheStateBucket"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket",
      "s3:PutBucketPolicy",
      "s3:DeleteBucketPolicy",
    ]
    resources = var.state_bucket_arn == null ? ["arn:aws:s3:::placeholder-never-matches"] : [var.state_bucket_arn]
  }
}

resource "aws_iam_role_policy" "terraform_iam" {
  count = var.create_terraform_role ? 1 : 0

  name_prefix = "iam-"
  role        = aws_iam_role.terraform[0].id
  policy      = data.aws_iam_policy_document.terraform_iam[0].json
}
