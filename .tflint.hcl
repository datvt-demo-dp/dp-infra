# tflint runs in CI. It is the check `terraform validate` is not: validate asks
# whether the configuration is well formed, tflint asks whether it is sensible
# -- a deprecated instance type, an unused declaration, a resource name that
# will not survive the next provider release.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.44.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}

config {
  call_module_type = "local"
}

# Each module is called with explicit arguments from `modules/environment`, and
# a default would hide a missing one rather than surface it.
rule "terraform_required_version" {
  enabled = true
}

rule "terraform_required_providers" {
  enabled = true
}

rule "terraform_documented_variables" {
  enabled = true
}

rule "terraform_documented_outputs" {
  enabled = true
}

rule "terraform_typed_variables" {
  enabled = true
}

rule "terraform_naming_convention" {
  enabled = true
  format  = "snake_case"
}

rule "terraform_unused_declarations" {
  enabled = true
}

rule "terraform_comment_syntax" {
  enabled = true
}

rule "terraform_deprecated_interpolation" {
  enabled = true
}

# Module sources are relative paths inside this repository, which carry the
# repository's own version.
rule "terraform_module_pinned_source" {
  enabled = false
}
