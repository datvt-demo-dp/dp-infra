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

output "https_listener_arn" {
  description = "HTTPS listener every UI attaches a host-header rule to."
  value       = aws_lb_listener.https.arn
}

output "certificate_arn" {
  description = "ARN of the UI certificate."
  value       = aws_acm_certificate.ui.arn
}

output "certificate_validation_records" {
  description = <<-EOT
    DNS records that must exist for the certificate to be issued.

    DNS is not managed here, so these are for a human to add at the registrar.
    `name` is fully qualified; a registrar whose host field is relative to the
    zone wants it with the domain suffix removed.
  EOT
  value = [
    for option in aws_acm_certificate.ui.domain_validation_options : {
      name  = option.resource_record_name
      type  = option.resource_record_type
      value = option.resource_record_value
    }
  ]
}
