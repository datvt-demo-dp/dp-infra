# One application load balancer per environment, shared by the Airflow UI and
# Metabase on separate listener ports.
#
# HTTP only: there is no custom domain and therefore no certificate, so the
# allow-listed CIDR on the security group is the whole of the access control.
# That is stated plainly rather than hidden, and the runbook says to narrow it.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

resource "aws_lb" "this" {
  name               = "${var.name_prefix}-data-platform"
  load_balancer_type = "application"
  internal           = false
  subnets            = var.subnet_ids
  security_groups    = [var.security_group_id]

  idle_timeout               = 300
  drop_invalid_header_fields = true
  enable_deletion_protection = var.enable_deletion_protection

  # Airflow's UI and Metabase both set cookies scoped to the host; without this
  # a browser can be handed a response for the other listener's app.
  desync_mitigation_mode = "defensive"

  tags = merge(var.tags, { Name = "${var.name_prefix}-data-platform" })
}
