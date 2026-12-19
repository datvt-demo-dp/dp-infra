output "bucket_names" {
  description = "Bucket names, keyed by purpose."
  value       = { for key, bucket in aws_s3_bucket.this : key => bucket.id }
}

output "bucket_arns" {
  description = "Bucket ARNs, keyed by purpose."
  value       = { for key, bucket in aws_s3_bucket.this : key => bucket.arn }
}

output "dbt_artifacts_bucket" {
  description = "Bucket holding the deployed dbt manifest and docs."
  value       = aws_s3_bucket.this["dbt-artifacts"].id
}

output "airflow_bucket" {
  description = "Bucket holding the Airflow DAG bundle and its remote task logs."
  value       = aws_s3_bucket.this["airflow"].id
}
