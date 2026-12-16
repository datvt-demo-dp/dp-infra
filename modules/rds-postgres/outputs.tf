output "endpoint" {
  description = "host:port of the instance."
  value       = aws_db_instance.this.endpoint
}

output "address" {
  description = "Hostname of the instance."
  value       = aws_db_instance.this.address
}

output "port" {
  description = "Port the instance listens on."
  value       = aws_db_instance.this.port
}

output "master_secret_arn" {
  description = "ARN of the Secrets Manager secret holding the master credentials and DSN."
  value       = aws_secretsmanager_secret.master.arn
}

output "identifier" {
  description = "The instance identifier."
  value       = aws_db_instance.this.identifier
}
