variable "environment" {
  description = "Environment name; prefixes the role names."
  type        = string
}

variable "github_owner" {
  description = "GitHub organization or user that owns the repositories."
  type        = string
}

variable "github_repositories" {
  description = "Repositories allowed to assume the deploy role."
  type        = list(string)

  validation {
    condition     = length(var.github_repositories) > 0
    error_message = "At least one repository must be allowed, or nothing can deploy."
  }
}

variable "terraform_repository" {
  description = "Repository allowed to assume the Terraform role."
  type        = string
  default     = "data-platform-infra"
}

variable "allowed_branches" {
  description = <<-EOT
    Branches allowed to assume these roles.

    nonprod is deployed from `nonprod`, prod from `main`. Naming the branches,
    rather than allowing `ref:*`, is what stops a throwaway branch from
    deploying to prod.
  EOT
  type        = list(string)

  validation {
    condition     = length(var.allowed_branches) > 0
    error_message = "At least one branch must be allowed."
  }
}

variable "allow_pull_requests" {
  description = <<-EOT
    Allow a job bound to this GitHub Environment to assume the deploy role.

    Needed in nonprod so a pull request's slim dbt build can fetch the deployed
    manifest; off in prod, where nothing on a pull request has any business
    holding prod credentials.
  EOT
  type        = bool
  default     = false
}

variable "oidc_provider_arn" {
  description = "ARN of the account's GitHub OIDC provider, from bootstrap."
  type        = string
}

variable "ecs_cluster_arn" {
  description = "Cluster the deploy role may update services and run tasks in."
  type        = string
}

variable "passable_role_arns" {
  description = "Task roles the deploy role may hand to ECS."
  type        = list(string)
}

variable "artifact_bucket_arns" {
  description = "Buckets the deploy role may read and write, for dbt artefacts and DAG bundles."
  type        = list(string)
  default     = []
}

variable "state_bucket_arn" {
  description = "Terraform state bucket, explicitly denied to the Terraform role's destructive actions."
  type        = string
  default     = null
}

variable "create_terraform_role" {
  description = "Create the plan/apply role as well as the deploy role."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}

variable "github_ids" {
  description = <<-EOT
    Numeric GitHub IDs for the owner and each repository.

    GitHub now issues OIDC tokens whose subject is immutable:
    `repo:<owner>@<owner id>/<repo>@<repo id>:...`, not `repo:<owner>/<repo>:...`.
    A trust policy written with plain names never matches such a token, and AWS
    only says "Not authorized to perform sts:AssumeRoleWithWebIdentity". Look the
    ids up with `gh api repos/<owner>/<repo> --jq .id` and
    `gh api orgs/<owner> --jq .id`. Leave a repository out and its subject keeps
    the plain-name form, for a repository still on the older format.
  EOT
  type = object({
    owner        = optional(string, "")
    repositories = optional(map(string), {})
  })
  default = {}
}
