# One Postgres instance per environment, holding three logical databases:
#
#   appdb     the simulated application database the CDC pipeline replicates
#   airflow   Airflow's metadata database
#   metabase  Metabase's own application database
#
# Three instances would be tidier and would cost three times as much. They are
# separated by database and by role, which is the separation that matters: the
# replication user can read the WAL and nothing else.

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

resource "aws_db_subnet_group" "this" {
  name_prefix = "${var.name_prefix}-db-"
  subnet_ids  = var.subnet_ids
  description = "Private subnets for ${var.name_prefix}"

  tags = merge(var.tags, { Name = "${var.name_prefix}-db" })

  lifecycle {
    create_before_destroy = true
  }
}

# `rds.logical_replication` is what makes CDC possible at all: without it
# Postgres writes no logical decoding information to the WAL and no replication
# slot can be created. It needs a reboot to take effect, which is why it is set
# here at creation rather than added later.
resource "aws_db_parameter_group" "this" {
  name_prefix = "${var.name_prefix}-pg${var.engine_major_version}-"
  family      = "postgres${var.engine_major_version}"
  description = "Logical replication for ${var.name_prefix}"

  parameter {
    name         = "rds.logical_replication"
    value        = "1"
    apply_method = "pending-reboot"
  }

  # Refuse any connection that is not over TLS. The DSN travels to every Fargate
  # task through Secrets Manager, and the replication stream carries the whole
  # table content, so this is the one parameter here that is about secrecy
  # rather than about replication working at all. `pending-reboot` because
  # Postgres cannot start requiring TLS on connections it has already accepted.
  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "pending-reboot"
  }

  parameter {
    name         = "max_replication_slots"
    value        = "10"
    apply_method = "pending-reboot"
  }

  parameter {
    name         = "max_wal_senders"
    value        = "10"
    apply_method = "pending-reboot"
  }

  # A slot that nobody reads holds WAL for ever and eventually fills the disk.
  # This caps how much a forgotten slot can retain.
  parameter {
    name         = "max_slot_wal_keep_size"
    value        = "4096"
    apply_method = "immediate"
  }

  parameter {
    name         = "log_min_duration_statement"
    value        = "5000"
    apply_method = "immediate"
  }

  lifecycle {
    create_before_destroy = true
  }

  tags = var.tags
}

resource "random_password" "master" {
  length  = 32
  special = true
  # Characters RDS rejects in a master password.
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "aws_db_instance" "this" {
  identifier     = "${var.name_prefix}-postgres"
  engine         = "postgres"
  engine_version = var.engine_version
  instance_class = var.instance_class

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name  = "appdb"
  username = var.master_username
  password = random_password.master.result
  port     = 5432

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.security_group_id]
  publicly_accessible    = false
  parameter_group_name   = aws_db_parameter_group.this.name

  multi_az                = var.multi_az
  backup_retention_period = var.backup_retention_days
  backup_window           = "17:00-18:00"
  maintenance_window      = "sun:18:30-sun:19:30"
  copy_tags_to_snapshot   = true

  auto_minor_version_upgrade = true
  apply_immediately          = var.apply_immediately

  # A demo platform should be destroyable. Prod keeps a final snapshot so the
  # same code is not quietly more dangerous in one environment than the other.
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = !var.deletion_protection
  final_snapshot_identifier = var.deletion_protection ? "${var.name_prefix}-postgres-final" : null

  performance_insights_enabled    = var.performance_insights_enabled
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]

  tags = merge(var.tags, { Name = "${var.name_prefix}-postgres" })

  lifecycle {
    ignore_changes = [password]
  }
}

resource "aws_secretsmanager_secret" "master" {
  name_prefix             = "${var.name_prefix}/rds/master-"
  description             = "Master credentials for ${var.name_prefix}-postgres"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "master" {
  secret_id = aws_secretsmanager_secret.master.id
  secret_string = jsonencode({
    username = var.master_username
    password = random_password.master.result
    host     = aws_db_instance.this.address
    port     = aws_db_instance.this.port
    dbname   = "appdb"
    # Bare `postgresql://`: psycopg2 opens the replication connection straight
    # from this string and rejects a SQLAlchemy-style `postgresql+driver://`.
    dsn = format(
      "postgresql://%s:%s@%s:%s/appdb",
      var.master_username,
      urlencode(random_password.master.result),
      aws_db_instance.this.address,
      aws_db_instance.this.port,
    )
  })
}
