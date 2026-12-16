output "arn" {
  description = "The load balancer's ARN."
  value       = aws_lb.this.arn
}

output "dns_name" {
  description = "Hostname the UIs are reached on."
  value       = aws_lb.this.dns_name
}

output "zone_id" {
  description = "Hosted zone id, if an alias record is ever added."
  value       = aws_lb.this.zone_id
}
