variable "aws_region" {
  description = "Region the state bucket is created in."
  type        = string
  default     = "ap-southeast-2"
}

variable "state_bucket_prefix" {
  description = <<-EOT
    Prefix for the state bucket's name; the account id is appended.

    Bucket names are globally unique, so a fixed name collides with somebody
    else's and the account id makes it unique without revealing anything that
    is not already in every ARN.
  EOT
  type        = string
  default     = "data-platform-tfstate"
}

variable "github_owner" {
  description = "GitHub organization owning the repositories."
  type        = string
  default     = "il-demo-datvt"
}

variable "terraform_repository" {
  description = "Repository whose workflows may assume the Terraform role."
  type        = string
  default     = "data-platform-infra"
}

variable "create_oidc_provider" {
  description = <<-EOT
    Create the GitHub OIDC provider.

    There can be only one per account. Set this to false if the account already
    has one, and it will be looked up instead.
  EOT
  type        = bool
  default     = true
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
  default = {
    owner = "369951446"
    repositories = {
      "data-platform-infra" = "1499752471"
    }
  }
}
