variable "environment" {
  description = "Environment name; prefixes the role and the integration."
  type        = string
}

variable "bucket_name" {
  description = "Bucket dlt stages Parquet in."
  type        = string
}

variable "path_prefix" {
  description = "Prefix within the bucket the integration may read. Scoped, not the whole bucket."
  type        = string
  default     = "dlt-staging"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
