# The environment's application secrets.
#
# Terraform creates each secret and seeds it with a placeholder; the real value
# is written once, out of band, by `scripts/set-secret.sh` or the console.
# `ignore_changes` then keeps Terraform from reporting a diff against the
# placeholder for ever, and -- more to the point -- keeps the real values out of
# the Terraform state file. A state file is not an encrypted secret store, and
# treating it as one is how credentials end up in a bucket somebody can read.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

locals {
  managed_secrets = {
    snowflake-dlt-private-key = {
      description = "PKCS#8 private key for the SVC_DLT service user"
      generated   = false
    }
    snowflake-dbt-private-key = {
      description = "PKCS#8 private key for the SVC_DBT service user"
      generated   = false
    }
    snowflake-metabase-private-key = {
      description = "PKCS#8 private key for the SVC_METABASE service user"
      generated   = false
    }
    discord-webhook-url = {
      description = "Discord webhook the pipelines post failures to"
      generated   = false
    }
  }
}

resource "aws_secretsmanager_secret" "this" {
  for_each = local.managed_secrets

  name_prefix             = "${var.name_prefix}/${each.key}-"
  description             = each.value.description
  recovery_window_in_days = var.recovery_window_days

  tags = merge(var.tags, { Name = "${var.name_prefix}/${each.key}" })
}

resource "aws_secretsmanager_secret_version" "placeholder" {
  for_each = aws_secretsmanager_secret.this

  secret_id     = each.value.id
  secret_string = "replace-me"

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# The mock advertising API's key is the one secret with no external owner, so
# there is no reason to make somebody paste it in: generating it here means the
# API and its client agree without a manual step.
resource "random_password" "ads_api_key" {
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "ads_api_key" {
  name_prefix             = "${var.name_prefix}/ads-api-key-"
  description             = "API key shared by the mock advertising API and its dlt client"
  recovery_window_in_days = var.recovery_window_days

  tags = merge(var.tags, { Name = "${var.name_prefix}/ads-api-key" })
}

resource "aws_secretsmanager_secret_version" "ads_api_key" {
  secret_id     = aws_secretsmanager_secret.ads_api_key.id
  secret_string = random_password.ads_api_key.result
}

# Airflow encrypts connection passwords and variables with this. Rotating it
# makes every stored connection unreadable, so it is generated once and then
# left alone.
resource "random_password" "airflow_fernet_key" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "airflow_fernet_key" {
  name_prefix             = "${var.name_prefix}/airflow-fernet-key-"
  description             = "Fernet key Airflow encrypts its connections with"
  recovery_window_in_days = var.recovery_window_days

  tags = merge(var.tags, { Name = "${var.name_prefix}/airflow-fernet-key" })
}

resource "aws_secretsmanager_secret_version" "airflow_fernet_key" {
  secret_id = aws_secretsmanager_secret.airflow_fernet_key.id
  # Airflow wants a 32-byte url-safe base64 key.
  secret_string = base64encode(random_password.airflow_fernet_key.result)

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# Signs Airflow's UI session cookies and its internal JWTs.
resource "random_password" "airflow_jwt_secret" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "airflow_jwt_secret" {
  name_prefix             = "${var.name_prefix}/airflow-jwt-secret-"
  description             = "Secret Airflow signs its API tokens and session cookies with"
  recovery_window_in_days = var.recovery_window_days

  tags = merge(var.tags, { Name = "${var.name_prefix}/airflow-jwt-secret" })
}

resource "aws_secretsmanager_secret_version" "airflow_jwt_secret" {
  secret_id     = aws_secretsmanager_secret.airflow_jwt_secret.id
  secret_string = random_password.airflow_jwt_secret.result

  lifecycle {
    ignore_changes = [secret_string]
  }
}
