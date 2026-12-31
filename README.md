# dp-infra

Terraform for the AWS and Snowflake sides of the data platform.

| Repository | Holds |
| --- | --- |
| **`dp-infra`** | this repository |
| [`dp-pipelines`](https://github.com/datvt-demo-dp/dp-pipelines) | dlt ingestion and Airflow DAGs |
| [`dp-dbt`](https://github.com/datvt-demo-dp/dp-dbt) | dbt models, tests, the dbt-runner image |

## What it builds

```
                 GitHub Actions ──OIDC──► data-platform-terraform (plan/apply)
                                └─OIDC──► <env>-github-deploy     (swap images)

┌──────────────────────── AWS, one VPC per environment ─────────────────────────┐
│  ALB :80   ──► airflow-api      (Fargate)                                     │
│  ALB :3000 ──► metabase         (Fargate)                                     │
│                airflow-core     (Fargate: scheduler + dag-processor           │
│                                  + triggerer in one task)                     │
│                  │                                                            │
│                  │ EcsRunTaskOperator, deferrable                             │
│                  ├──► <env>-ingest-*     dlt: one task per pipeline           │
│                  └──► <env>-dbt-runner   dbt build                            │
│                                                                               │
│  RDS Postgres (private subnets, rds.logical_replication=1)                    │
│    appdb · airflow · metabase                                                  │
│  S3: dbt-artifacts · airflow                    Secrets Manager                │
│  SNS ──► Lambda ──► Discord                     CloudWatch Logs + alarms       │
└───────────────────────────────────────┬───────────────────────────────────────┘
                                        │ key-pair auth, internal stage
┌───────────────────────── Snowflake, one database per environment ─────────────┐
│  NONPROD / PROD                                                               │
│    LANDING → RAW_HISTORY + SNAPSHOTS → STAGING → INTERMEDIATE → MARTS         │
│  Warehouses: *_LOADING_WH · *_TRANSFORMING_WH · *_REPORTING_WH                │
│  Roles:      *_LOADER · *_TRANSFORMER · *_REPORTER · *_ADMIN                  │
│  Users:      SVC_DLT_* · SVC_DBT_* · SVC_METABASE_*   (key-pair only)         │
│  Resource monitor caps the monthly credits                                     │
└───────────────────────────────────────────────────────────────────────────────┘
```

## Layout

```
bootstrap/     run once per account: state bucket, GitHub OIDC provider,
               the Terraform role. Its own state is a local file, because a
               state bucket cannot bootstrap itself.
modules/
  network/                       VPC, subnets, security groups, S3 endpoint
  alb/                           one load balancer, a listener per UI
  rds-postgres/                  one instance, three logical databases
  ecs-cluster/                   cluster, log group, execution role
  ecs-task-definition/           reusable; Terraform owns it, deploys choose
                                 the image tag
  fargate-service/               service, target group, listener, Cloud Map
  airflow/                       api-server + core, the init task, task role
  metabase/                      service and its application database
  s3-buckets/                    two buckets, TLS-only, lifecycle
  secrets/                       placeholders Terraform never sees the value of
  alerts/                        SNS, the Discord forwarder, the RDS alarms
  iam-github-oidc/               per-environment deploy role
  snowflake-environment/         database, schemas, warehouses, roles, users
  environment/                   composes all of the above into one environment
envs/nonprod/  envs/prod/        thin callers; the difference is terraform.tfvars
local/                           a subset, against Floci, on a laptop
scripts/                         key pairs, secrets, running a task by hand
```

`envs/nonprod` and `envs/prod` call the same `modules/environment` with
different variable values. That is the point: "nonprod behaves like prod" is
checkable by diffing two `terraform.tfvars` files rather than by reading two
diverging configurations.

## The decisions worth arguing about

**No NAT gateway.** Fargate tasks run in public subnets with public IPs and
security groups that allow no inbound traffic except from the load balancer. A
NAT gateway would cost more per month than every other resource in an
environment put together, to buy an egress path these tasks do not need. The
database is in private subnets with no route out at all.

**One RDS instance, three databases.** `appdb`, `airflow` and `metabase`.
Three instances would be tidier and cost three times as much; the separation
that matters is by database and by role, not by instance.

**Terraform owns the task definitions; deploys choose the image.** A deploy
saves its image tag in Parameter Store (`/data-platform/<env>/images/<name>`),
then registers a revision with that image. Terraform reads the tag back and
follows the newest revision, so an apply keeps the deployed image and still
applies every change to cpu, memory, roles, settings and secrets. Changing the
settings of Airflow or Metabase restarts them.

This used to be `ignore_changes = [container_definitions]`. That protected the
image, but it also ignored settings and secrets: a removed secret was deleted
while the live definition still listed it, and the container could not start.

**One task definition per ingestion pipeline.** They share an image, but each
lists only its own settings and secrets, so one pipeline's missing secret cannot
stop another. They are the entries of a map in
`modules/environment/pipelines.tf`; adding a pipeline means adding an entry
there, one in `local/main.tf`, and a line in `modules/secrets` if it has a
secret. Apply that before the pipelines repository deploys the DAG.

**Secrets are created empty.** Terraform creates each secret, seeds it with
`replace-me`, and then ignores the value. The real value is written once by
`scripts/set-secret.sh`. A Terraform state file is not an encrypted secret
store, however carefully the bucket is configured. The exceptions are the values
Terraform generates itself — the RDS password, the Airflow Fernet key, the
advertising API key — which are in state because they have to be, and which the
runbook says to rotate out of band.

**Key-pair authentication for every Snowflake identity.** No passwords
anywhere. Snowflake has been phasing out single-factor password authentication
for service users, and a password in a secret store is replayable by anybody who
reads it.

**TLS and a real login, instead of an IP allow-list.** The UIs are open to
`0.0.0.0/0` on purpose. That used to be indefensible — the load balancer served
plain HTTP and Airflow ran `SimpleAuthManager` with every user an admin, so the
CIDR list really was the only control — but an allow-list was never security in
the first place, only a stand-in for the authentication that did not exist. It
also cannot work when the operator's address is dynamic.

What carries the load now:

* a wildcard ACM certificate on a single HTTPS listener, with host-header rules
  telling the two UIs apart (`airflow-nonprod.datvt.me`,
  `metabase-nonprod.datvt.me`);
* port 80 exists only to redirect, so a password cannot cross the network in
  clear text because somebody typed a hostname without a scheme;
* an unmatched `Host` gets a 404, so the load balancer's own hostname exposes
  nothing;
* Airflow's FAB auth manager, with real accounts and roles, replacing
  `SimpleAuthManager`;
* Metabase's own login. A helper container claims the admin account as soon as
  Metabase first starts, with a generated password.

DNS is **not** in Route 53 — the domain is at an external registrar — so the
certificate's validation record and the two host records are added by hand, once.
`terraform output certificate_validation_records` and `terraform output
ui_dns_records` print exactly what to add. ACM reuses one validation record per
domain per account and region, so a wildcard means that happens once rather than
per hostname per environment.

**What is still missing** is rate limiting on the two login pages, and managed
rule coverage: there is no WAF, because a web ACL costs more per month than the
load balancer. That is the honest weak point now, and `.checkov.yml` says so
where it skips `CKV2_AWS_28`. Everything behind an open port requires a
password; nothing behind it is unauthenticated.

## Getting it running

Once per account: `make bootstrap`, then `make keys`. Fill in
`envs/<env>/terraform.tfvars` and `backend.hcl`, and the GitHub secrets
[below](#secrets-and-variables). Then, for each environment:

```bash
make init
make apply           # or push to `nonprod`
make output          # the CNAMEs to add at the registrar
make secrets         # from .keys/
make airflow-init    # databases, Airflow's schema and its admin
make wake            # restart the services with the real secrets
```

The images must exist and be public before the services can start: ECS pulls
them from GHCR without a login. The generated admin passwords are in Secrets
Manager; `make output` shows where.

There is no replication bootstrap step. The first `ingest-app-db` run creates
the publication and the slot and loads the initial snapshot, because Postgres
exports a consistent snapshot only at the moment it creates the slot -- so the
run that creates the slot is the only run that can load what came before it.
`make ingest` just runs that now instead of waiting for the hourly
schedule.

## Local development

```bash
make local-apply    # apply to the Floci of the pipelines repository's compose stack
make local-destroy
```

**What this proves, and what it does not.** Floci emulates the AWS API locally,
and `local/` applies the network, bucket, secret, cluster and task-definition
modules against it, including a task definition that can be read
back and checked. That catches a mistake in the networking or the IAM wiring in
seconds instead of eight minutes into a real apply.

The task definitions are the ones the local Airflow launches. They load into
your own `dat_dev_*` schemas in nonprod Snowflake, with the key made for
`scripts/snowflake-developer.sql`.

It does not cover RDS, the load balancer, the services or the Lambda.
They need Docker-backed emulation whose behaviour varies by Floci version. The scope is
declared at the top of `local/main.tf`.

The containers themselves run locally through the compose stack in the
pipelines repository, which is the more useful half of local development: the
same image, run the same way, with a real Postgres behind it.

## Checks

| Check | Command | What it catches |
| --- | --- | --- |
| Formatting | `make fmt-check` | drift in style |
| Validation | `make validate` | syntax, references, types — every root **and** every module on its own |
| tflint | `make lint` | deprecated arguments, unused declarations, bad naming |
| checkov | `make security` | misconfiguration, against `.checkov.yml`'s documented skips |
| Floci | `make local-apply` | that the modules actually create what they describe |
| Plan | CI, on every pull request | what a change would do to nonprod |
| Drift | CI, weekly | that the real infrastructure still matches the code |

Validating each module standalone matters because a module not called by any
root is never reached by the roots' validation, and would rot unnoticed.

The weekly drift check is not there to prevent drift but to notice it. Deploys
register task definitions outside Terraform, so an empty plan every Monday is
the evidence that Terraform and the deploys agree on what is live.

## CI/CD

```
feature/* ──PR──► nonprod ──(merge: apply nonprod)──► PR ──► main ──(apply prod: by hand)
```

Prod is applied only by starting its workflow by hand, and it waits for an
approval on the `prod` environment. Changes reach `main` through pull requests.

A pull request runs format, validate, tflint and checkov, then plans
nonprod and posts the plan as a comment it updates in place. A merge runs
plan and apply as two steps over one saved plan file, so the apply does exactly
what the plan said.

The Snowflake private key is written to a file from a secret and deleted
afterwards, never passed as a variable: a variable's value appears in the plan
output and, with debug logging on, in the job log.

### Secrets and variables

Repository secrets, on the infra repository:

| Name | What |
| --- | --- |
| `AWS_TERRAFORM_ROLE_ARN` | from `bootstrap`'s output |
| `AWS_OIDC_PROVIDER_ARN` | from `bootstrap`'s output |
| `SNOWFLAKE_TERRAFORM_PRIVATE_KEY` | the whole PKCS#8 PEM |
| `SNOWFLAKE_ORGANIZATION_NAME`, `SNOWFLAKE_ACCOUNT_NAME` | the two halves of the account identifier |
| `SNOWFLAKE_DLT_PUBLIC_KEY`, `SNOWFLAKE_DBT_PUBLIC_KEY`, `SNOWFLAKE_METABASE_PUBLIC_KEY` | PEM bodies, no header lines |
| `DISCORD_WEBHOOK_URL` | the alert channel |

Repository variables:

| Name | What |
| --- | --- |
| `TF_STATE_BUCKET` | from `bootstrap`'s output |
| `AWS_REGION` | defaults to `ap-southeast-2` |
| `ALLOWED_INGRESS_CIDR` | **narrow this** |

## What it costs

Per environment, per month, at `ap-southeast-2` (Sydney) list prices, taken from
the public price list rather than estimated: Fargate ARM is **$0.03885** per
vCPU-hour and **$0.00426** per GB-hour, an ALB is **$0.0252** per hour plus
**$0.008** per LCU-hour, RDS PostgreSQL Single-AZ is **$0.025** per hour for
`db.t4g.micro` and **$0.051** for `db.t4g.small`, and gp3 storage is **$0.138**
per GB-month.

| | nonprod | prod |
| --- | --- | --- |
| RDS (`db.t4g.micro` 20 GiB / `db.t4g.small` 50 GiB) | $21 | $44 |
| ALB, assuming 1 LCU | $24 | $24 |
| Airflow (api 0.5 vCPU + core 1 vCPU / 4 GiB) | $58 | $58 |
| Metabase (1 vCPU / 2 GiB) | $35 | $35 |
| S3, CloudWatch, Secrets Manager, Lambda (estimated) | $4 | $6 |
| **Always on** | **$142** | **$167** |

Roughly **$309/month** for both, excluding Snowflake credits. Everything runs
around the clock. `make sleep ENV=nonprod` takes the three Fargate services to
zero until `make wake`, but RDS and the ALB are still billed, and sleeping for
more than about five hours invalidates the replication slot. Discord gets an alert
that Airflow is not running, and another when it is back.

**This is not a free-tier deployment.** The twelve-month free tier covers 750
hours of a `db.t3`/`db.t4g.micro` RDS instance, which pays for nonprod's database
and nothing else — Fargate and the ALB bill from the first hour. Run one
environment rather than two.

The Snowflake side is capped separately by a resource monitor per environment —
30 credits in nonprod, 70 in prod — which warns at 60% and 80%, refuses new
queries at 95% and kills running ones at 100%.

Three choices do most of that work: no NAT gateway, ARM64 Fargate everywhere,
and `auto_suspend = 60` on every warehouse. The first is the largest — one NAT
gateway in Sydney is $0.059 an hour, $43 a month before a byte goes through it,
and $0.059 a GB after that. Instead the tasks run in public subnets with a
public IP and a security group that admits nothing but the load balancer, S3
traffic takes a **gateway** endpoint attached to both route tables — the one
endpoint type with no hourly charge — and the database sits in private subnets
with no route out at all.
