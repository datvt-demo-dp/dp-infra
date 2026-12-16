variable "name_prefix" {
  description = "Prefix for the family name, normally the environment."
  type        = string
}

variable "task_name" {
  description = "Task name; the family becomes `<name_prefix>-<task_name>`."
  type        = string
}

variable "aws_region" {
  description = "Region, for the awslogs driver."
  type        = string
}

variable "cpu" {
  description = "Task CPU units. 256 = 0.25 vCPU."
  type        = string
  default     = "512"
}

variable "memory" {
  description = "Task memory in MiB. Must be a combination Fargate allows for this CPU."
  type        = string
  default     = "1024"
}

variable "cpu_architecture" {
  description = <<-EOT
    ARM64 or X86_64. ARM64 Fargate is about 20% cheaper, but the pipeline and
    dbt repositories build their images for amd64 only -- a GitHub-hosted runner
    is amd64, and building arm64 there means QEMU emulation, which for images
    that compile Python wheels is slow enough to matter. An ARM64 task
    definition pulling an amd64 image fails at start with "exec format error",
    so the default follows what is actually built. To use ARM64, add
    `platforms: linux/arm64` to the build steps in both repositories first.
  EOT
  type        = string
  default     = "X86_64"

  validation {
    condition     = contains(["ARM64", "X86_64"], var.cpu_architecture)
    error_message = "cpu_architecture must be ARM64 or X86_64."
  }
}

variable "execution_role_arn" {
  description = "Role the ECS agent assumes to pull images and inject secrets."
  type        = string
}

variable "task_role_arn" {
  description = "Role the container's own code assumes. Null for a task that needs no AWS access."
  type        = string
  default     = null
}

variable "registry_credentials_arn" {
  description = "Secret holding the GHCR pull credentials. Null for a public image."
  type        = string
  default     = null
}

variable "log_group_name" {
  description = "CloudWatch log group for the containers."
  type        = string
}

variable "containers" {
  description = "The containers in this task."
  type = list(object({
    name                     = string
    image                    = string
    essential                = optional(bool, true)
    command                  = optional(list(string), null)
    entry_point              = optional(list(string), null)
    ports                    = optional(list(number), [])
    environment              = optional(map(string), {})
    secrets                  = optional(map(string), {})
    health_check_command     = optional(string, null)
    readonly_root_filesystem = optional(bool, false)
    depends_on_containers = optional(list(object({
      name      = string
      condition = string
    })), [])
  }))

  validation {
    condition     = length(var.containers) > 0
    error_message = "A task definition needs at least one container."
  }

  validation {
    condition = alltrue([
      for container in var.containers :
      alltrue([
        for dependency in container.depends_on_containers :
        contains(["START", "COMPLETE", "SUCCESS", "HEALTHY"], dependency.condition)
      ])
    ])
    error_message = "A container dependency condition must be START, COMPLETE, SUCCESS or HEALTHY."
  }
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
