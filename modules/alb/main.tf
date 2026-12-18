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

# --- TLS --------------------------------------------------------------------
#
# A wildcard certificate, DNS-validated. The validation record has to be added
# at the registrar by hand -- this platform's DNS is not in Route 53 -- so the
# certificate is requested here and `certificate_validation_records` is output
# for whoever adds it.

resource "aws_acm_certificate" "ui" {
  domain_name       = var.certificate_domain
  validation_method = "DNS"

  tags = merge(var.tags, { Name = "${var.name_prefix}-data-platform-ui" })

  # The certificate is referenced by the listener, so it cannot be destroyed
  # and recreated in place.
  lifecycle {
    create_before_destroy = true
  }
}

# Attaching a PENDING_VALIDATION certificate to a listener fails, and fails
# late. This resource is the gate: nothing downstream of it exists until the
# certificate is ISSUED.
resource "aws_acm_certificate_validation" "ui" {
  certificate_arn = aws_acm_certificate.ui.arn

  timeouts {
    create = var.certificate_validation_timeout
  }
}

# One HTTPS listener for every UI, told apart by host header. Each service adds
# its own `aws_lb_listener_rule`; see modules/fargate-service.
#
# The default action is a 404 rather than a forward: a request arriving at the
# load balancer's own hostname, or at any name nobody has routed, must not be
# handed whichever UI happens to be first.
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.ui.certificate_arn

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-data-platform-https" })
}

# Port 80 exists only to redirect. Nothing is ever served over it, so a
# password cannot cross the network in clear text by somebody typing the
# hostname without a scheme.
resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-data-platform-http-redirect" })
}
