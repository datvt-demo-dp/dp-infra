output "bucket_names" {
  description = "Bucket names, keyed by purpose."
  value       = { for key, bucket in aws_s3_bucket.this : key => bucket.id }
}

output "bucket_arns" {
  description = "Bucket ARNs, keyed by purpose."
  value       = { for key, bucket in aws_s3_bucket.this : key => bucket.arn }
}

output "dlt_staging_bucket" {
  description = "Bucket dlt stages Parquet in for Snowflake to COPY from."
  value       = aws_s3_bucket.this["dlt-staging"].id
}

output "dlt_staging_bucket_arn" {
  description = "ARN of the dlt staging bucket, for the Snowflake storage integration."
  value       = aws_s3_bucket.this["dlt-staging"].arn
}

output "dbt_artifacts_bucket" {
  description = "Bucket holding the deployed dbt manifest and docs."
  value       = aws_s3_bucket.this["dbt-artifacts"].id
}

output "airflow_bucket" {
  description = "Bucket holding the Airflow DAG bundle and its remote task logs."
  value       = aws_s3_bucket.this["airflow"].id
}

output "airflow_bucket_arn" {
  description = "ARN of the Airflow bucket."
  value       = aws_s3_bucket.this["airflow"].arn
}
