variable "environment" {
  description = "nonprod or prod."
  type        = string
}

variable "aws_region" {
  description = "Region the log configuration points at."
  type        = string
}

variable "cpu_architecture" {
  description = "X86_64 or ARM64. Must match what the images were built for."
  type        = string
  default     = "X86_64"
}

variable "ads_api_image" {
  description = "The mock advertising API image."
  type        = string
}

variable "seeder_image" {
  description = "The application-database seeder image."
  type        = string
}

variable "cluster_arn" {
  description = "ECS cluster the API service runs in."
  type        = string
}

variable "execution_role_arn" {
  description = "Task execution role: pulls images and reads secrets."
  type        = string
}

variable "seeder_task_role_arn" {
  description = "Task role for the seeder. The API needs none; it talks to nothing."
  type        = string
}

variable "log_group_name" {
  description = "CloudWatch log group both tasks write to."
  type        = string
}

variable "service_discovery_namespace_id" {
  description = "Private DNS namespace the API registers `ads-api` in."
  type        = string
}

variable "ads_api_host" {
  description = "Private DNS name the ingestion task reaches the API on."
  type        = string
}

variable "vpc_id" {
  description = "VPC the API service runs in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets for the API service's tasks."
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group for the API service's tasks."
  type        = string
}

variable "enable_execute_command" {
  description = "Allow `ecs execute-command` into the API container."
  type        = bool
  default     = false
}

variable "appdb_dsn_secret_arn" {
  description = "Secrets Manager ARN (with JSON key selector) of the application database DSN."
  type        = string
}

variable "ads_api_key_secret_arn" {
  description = "Secrets Manager ARN of the API key both sides share."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
