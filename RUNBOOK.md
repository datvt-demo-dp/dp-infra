# Runbook

Two parts: **bringing the platform up for the first time**, in order, and
**operating it** once it is up.

Everything here assumes you are in the root of this repository with the `aws`
CLI configured and `terraform` on the path.

---

## Part 1 — first run

Allow about an hour. Most of it is waiting for RDS.

### 1. Snowflake account

Sign up for a trial at <https://signup.snowflake.com> on **AWS**, ideally in the
same region as the platform (`ap-southeast-2`). Cross-region works and adds egress
cost and latency to every load.

From the Snowflake UI, note the account identifier:

```sql
SELECT CURRENT_ORGANIZATION_NAME(), CURRENT_ACCOUNT_NAME();
```

Those two values are `snowflake_organization_name` and `snowflake_account_name`.

### 2. Key pairs

```bash
make keys
```

This writes four key pairs to `./.keys` (gitignored) and prints exactly what to
paste where. It generates keys only for users that do not already have one, so
it is safe to re-run.

Run the `CREATE USER SVC_TERRAFORM` block it prints in a Snowflake worksheet as
`ACCOUNTADMIN`. Terraform cannot create the user it connects as.

Verify before going further — a key Snowflake has not accepted fails the first
apply at the worst moment:

```sql
DESC USER SVC_TERRAFORM;   -- RSA_PUBLIC_KEY_FP should not be null
```

### 3. Bootstrap the AWS account

Once per account, from your laptop, with credentials that can create IAM roles:

```bash
make bootstrap
```

Creates the Terraform state bucket, the GitHub OIDC provider and the
`data-platform-terraform` role. Its state is a **local file** — `bootstrap`
cannot store its state in the bucket it is creating. Keep
`bootstrap/terraform.tfstate`; everything in it can be recreated, but recreating
it means importing the bucket.

Note the three outputs: `state_bucket`, `oidc_provider_arn`,
`terraform_role_arn`.

### 4. GitHub secrets and variables

On **this** repository (`Settings → Secrets and variables → Actions`):

```bash
gh secret set AWS_TERRAFORM_ROLE_ARN          --body "<terraform_role_arn>"
gh secret set AWS_OIDC_PROVIDER_ARN           --body "<oidc_provider_arn>"
gh secret set SNOWFLAKE_ORGANIZATION_NAME     --body "<org>"
gh secret set SNOWFLAKE_ACCOUNT_NAME          --body "<account>"
gh secret set SNOWFLAKE_TERRAFORM_PRIVATE_KEY < .keys/snowflake_terraform_key.p8
gh secret set DISCORD_WEBHOOK_URL             --body "<webhook>"

# PEM bodies only: no BEGIN/END lines, no newlines.
for user in dlt dbt metabase; do
  gh secret set "SNOWFLAKE_$(echo "$user" | tr '[:lower:]' '[:upper:]')_PUBLIC_KEY" \
    --body "$(grep -v -- '-----' ".keys/snowflake_${user}_key.pub" | tr -d '\n')"
done

gh variable set TF_STATE_BUCKET      --body "<state_bucket>"
gh variable set AWS_REGION           --body "ap-southeast-2"
gh variable set ALLOWED_INGRESS_CIDR --body "<your.ip.address>/32"
```

The GitHub Environments `nonprod` and `prod` already exist on all three
repositories; put the environment-scoped secrets in them.

**The prod approval gate is not active, and cannot be on this plan.** The
`apply prod` workflow names `environment: prod` so that a required reviewer
would hold it, but required reviewers — like branch protection and rulesets —
are a paid feature for **private** repositories, and `il-demo-datvt` is on the
free plan. GitHub refuses the rule with HTTP 422. So prod is applied only by
starting the workflow by hand; a merge to `main` applies nothing.

Two ways to make the gate real:

1. **GitHub Team** ($4/user/month) turns on rulesets, branch protection and
   required reviewers, and every workflow in these repositories starts
   behaving as written with no change to the code.
2. **Make the repositories public.** All three features are free on public
   repos. Nothing here contains a credential — secrets are GitHub secrets and
   Secrets Manager placeholders — so this is viable, but it also publishes the
   account structure and the Snowflake object names.

Until one of those is chosen, treat `main` as protected by convention. The
CODEOWNERS files are committed and will start being enforced the moment
protection can be enabled.

### 5. Fill in the tfvars

In `envs/nonprod/terraform.tfvars` and `envs/prod/terraform.tfvars`:

- `snowflake_organization_name`, `snowflake_account_name`
- the three `snowflake_*_public_key` values `make keys` printed
- `github_oidc_provider_arn`
- `certificate_domain` — the wildcard the UI certificate is issued for, e.g.
  `*.datvt.me`
- `airflow_hostname`, `metabase_hostname` — the public names the UIs answer on
- `airflow_admin_email` — the address on the Airflow admin account
- `allowed_ingress_cidrs` — `0.0.0.0/0` is a legitimate setting now: TLS
  terminates at the load balancer and both UIs require a login. Narrow it only
  if every operator has a static address; it is defence in depth, not the
  defence.

### 5b. DNS, at the registrar

DNS is not managed by Terraform. Two rounds of records, in this order.

**Before the first apply** — the certificate cannot issue, and the HTTPS
listener cannot attach it, until this exists:

```bash
cd envs/nonprod && terraform apply \
  -target='module.environment.module.load_balancer.aws_acm_certificate.ui'
terraform output certificate_validation_records
```

Add that CNAME at the registrar. A registrar whose host field is relative to
the zone — Namecheap's is — wants the name with `.<domain>.` stripped: enter
`_abc123`, not `_abc123.datvt.me`, or you create `_abc123.datvt.me.datvt.me`
and validation never completes. ACM reuses one validation record per domain per
account and region, so this is done **once**, not per hostname or per
environment.

**After the apply**, point the hostnames at the load balancer:

```bash
terraform output ui_dns_records
```

Two CNAMEs, both to the load balancer's hostname. CNAME rather than A: the
load balancer's addresses change.

### 6. Apply nonprod

```bash
cp envs/nonprod/backend.hcl.example envs/nonprod/backend.hcl   # fill in the bucket
make init ENV=nonprod
make plan ENV=nonprod     # read it
make apply ENV=nonprod
```

Expect 10–15 minutes, nearly all of it RDS.

### 7. Populate the secrets

Terraform created these with placeholder values and does not know the real ones:

```bash
cd envs/nonprod && terraform output secrets_to_populate && cd ../..

./scripts/set-secret.sh nonprod snowflake-dlt-private-key      .keys/snowflake_dlt_key.p8
./scripts/set-secret.sh nonprod snowflake-dbt-private-key      .keys/snowflake_dbt_key.p8
./scripts/set-secret.sh nonprod snowflake-metabase-private-key .keys/snowflake_metabase_key.p8
echo -n '<discord webhook>' | ./scripts/set-secret.sh nonprod discord-webhook-url
```

And the GHCR pull credentials — a **classic** GitHub token with `read:packages`
and nothing else (fine-grained tokens cannot read packages):

```bash
aws secretsmanager put-secret-value \
  --secret-id "$(cd envs/nonprod && terraform output -raw ghcr_secret_arn)" \
  --secret-string '{"username":"vuthanhdatt","password":"ghp_..."}'
```

### 8. Build and push the images

The services cannot start until the images exist. In each application
repository, merge to `nonprod`, or run the CI workflow by hand.

### 9. Initialise Airflow and the source database

```bash
make airflow-init ENV=nonprod
```

Creates the `airflow` and `metabase` databases — RDS creates only `appdb` — and
migrates Airflow's schema.

Then load the application's tables. The database is private, so this goes through
SSM (`session-manager-plugin` has to be installed):

```bash
gunzip -c appdb.sql.gz | ./scripts/db.sh nonprod -q -v ON_ERROR_STOP=1
make db ENV=nonprod           # or a psql prompt, to change rows by hand
```

**There is no replication bootstrap step.** The first `ingest_app_db` run
creates the publication and the slot and loads the initial snapshot. Postgres
exports a consistent snapshot only at the moment it creates the slot, so the run
that creates the slot is the only run that can load what existed beforehand; a
separate bootstrap that threw the snapshot away would leave the landing zone
permanently missing the past and every later run green with nothing to do.

From the Airflow UI, unpause `ingest_app_db` and `transform_dbt` and trigger the
first; the second follows automatically. Leave `ingest_ads_api` paused: no
environment runs an advertising API. Or from the command line:

```bash
make ingest ENV=nonprod       # first CDC run: creates the slot, lands the snapshot
./scripts/run-task.sh nonprod nonprod-dbt-runner dbt build
```

### 9b. Sign in to Airflow

The init task creates one admin account. Terraform generates its password, so
the password is in the state file until you change it:

```bash
cd envs/nonprod && terraform output airflow_admin
aws secretsmanager get-secret-value \
  --secret-id "$(terraform output -raw airflow_admin_password_secret_arn)" \
  --query SecretString --output text
```

Change it from the Airflow UI after the first login. That is the only thing
that actually removes it from state; rotating the secret alone does not, since
Airflow stores a hash of its own.

To add more people, create them as Airflow users with a role narrower than
`Admin` — everyone who gets past the login is otherwise an administrator, which
one account makes easy to forget.

### 10. Metabase

```bash
make urls ENV=nonprod
```

Create the admin account through the UI. Then add the Snowflake connection
using the values in `terraform output metabase_connection` and the **private
key** from `.keys/snowflake_metabase_key.p8`. Terraform does not create this
connection: it would have to hold the private key in state to do so, and a BI
tool's warehouse credential is precisely the thing worth keeping out of a state
file.

### 11. prod

Prod differs in exactly the ways `envs/prod/terraform.tfvars` says and no others.
It is built for a demo and destroyed afterwards. Allow half a day, and do it at
least a day ahead. `main` must already hold what nonprod runs.

1. Start the **Apply prod** workflow in this repository.
2. `make init ENV=prod`, then fill the secrets as in step 7 with `prod`, the GHCR
   credentials included.
3. Add the two CNAMEs from `terraform output ui_dns_records` at the registrar. The
   certificate's validation record is shared with nonprod and already there.
4. Fill the `prod` GitHub environments:
   - pipelines and dbt: secret `AWS_DEPLOY_ROLE_ARN` (from `terraform output`)
   - dbt: secrets `DBT_SNOWFLAKE_ACCOUNT`, `DBT_SNOWFLAKE_USER`
     (`SVC_DBT_PROD`), `DBT_SNOWFLAKE_ROLE` (`PROD_TRANSFORMER`),
     `DBT_SNOWFLAKE_WAREHOUSE` (`PROD_TRANSFORMING_WH`), `DBT_SNOWFLAKE_DATABASE`
     (`PROD`) and `DBT_SNOWFLAKE_PRIVATE_KEY`; variables `DBT_ARTIFACTS_BUCKET`
     and `DBT_AS_OF_DATE` (`2026-12-01`)
5. `make airflow-init ENV=prod`, then start **Deploy prod** in the pipelines
   repository. The services cannot become healthy before both are done.
6. Load the data, then start **Deploy prod** in the dbt repository.
7. In Airflow, unpause `ingest_app_db` and `transform_dbt`.

To destroy it afterwards, set `allow_destructive_operations = true` in
`envs/prod/terraform.tfvars`, apply, and run `terraform destroy` in `envs/prod`.
`make destroy` refuses prod on purpose.

---

## Part 2 — operating it

### The pipeline has stopped

Check in this order. Each step rules out the one below it.

```bash
# 1. Is Airflow's scheduler running at all? A dead scheduler keeps the UI up
#    and simply never runs anything.
aws ecs describe-services --cluster nonprod-data-platform \
  --services nonprod-airflow-core \
  --query 'services[0].{desired:desiredCount,running:runningCount,status:status}'

# 2. Did the task start and fail, or never start?
aws ecs list-tasks --cluster nonprod-data-platform \
  --family nonprod-ingestion --desired-status STOPPED --max-items 5

# 3. Why did it stop? `stoppedReason` distinguishes an application failure from
#    an image pull failure, which look identical in the Airflow UI.
aws ecs describe-tasks --cluster nonprod-data-platform --tasks <task-arn> \
  --query 'tasks[0].{reason:stoppedReason,containers:containers[].{name:name,exit:exitCode,reason:reason}}'

# 4. What did it say?
aws logs tail /aws/ecs/nonprod-data-platform --since 1h --follow
```

`CannotPullContainerError` means the GHCR secret is wrong or the token expired.
`ResourceInitializationError` on a secret means the execution role is not
allowed to read it — check `readable_secret_arns` in `modules/environment`.

### Free storage on the database is falling

Almost always a replication slot nobody is reading. Postgres retains every WAL
segment an inactive slot might still need, indefinitely.

```sql
-- From a task with database access:
SELECT slot_name, active, restart_lsn,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained
FROM pg_replication_slots;
```

If `active` is false and `retained` is large, the pipeline has not run — or has
been failing before it confirms its flush position. Fix the pipeline first: the
slot is doing its job. Only if the slot is genuinely abandoned:

```sql
SELECT pg_drop_replication_slot('dlt_nonprod_slot');
```

That **discards the change log**. Everything after the last successful load is
gone from the WAL, so the next run needs a fresh initial snapshot:

```bash
./scripts/run-task.sh nonprod nonprod-ingestion dataplatform ingest-app-db --reset
```

The landing zone is append-only, so the old history survives and the SCD2 models
rebuild from it. What is lost is the window between the last load and the reset.

`max_slot_wal_keep_size` is set to 4 GiB, which caps how much a forgotten slot
can retain before Postgres invalidates it — a bounded failure instead of a full
disk.

That cap is also why nonprod is not left asleep: an idle RDS still writes about
0.7 GB of WAL an hour, so `make sleep` for more than about five hours
invalidates the slot, and ingestion then needs the reset above.

### A dbt test failed

The Discord message names the failing nodes. Failures are stored, not just
counted:

```sql
SELECT * FROM NONPROD.DBT_TEST_FAILURES.<test_name> LIMIT 100;
```

If an SCD2 invariant test failed — overlapping windows, two current versions, a
gap, a missing version number — treat it as a bug in `scd2_from_cdc`, not as
bad data. Those properties hold for any input the macro is correct for; a
failure means the macro is wrong. Reproduce it as a unit test in
`unit_tests/hist_app__users.yml` before changing the macro.

### Rolling back a deploy

Images are tagged `sha-<commit>`, so a rollback is a re-register of the previous
image rather than a rebuild:

```bash
aws ecs describe-task-definition --task-definition nonprod-dbt-runner:41 \
  --query 'taskDefinition.containerDefinitions[0].image'

# Re-run the deploy workflow against the earlier commit, or register by hand
# with scripts/deploy_image.sh in the application repository.
```

Airflow needs no redeploy: it launches by family name and picks up the newest
ACTIVE revision on the next run.

### Rotating a credential

```bash
./scripts/set-secret.sh nonprod snowflake-dbt-private-key .keys/new_key.p8
aws ecs update-service --cluster nonprod-data-platform \
  --service nonprod-airflow-core --force-new-deployment
```

A secret is injected at container start, so anything already running still holds
the old value. One-shot tasks pick it up on their next run; services need the
redeploy.

For the **RDS master password** — the one credential Terraform generates and
therefore holds in state — rotate it in the RDS console, then update the secret.
`aws_db_instance` has `ignore_changes = [password]`, so Terraform will not
revert it.

### Costs are higher than expected

```bash
aws ce get-cost-and-usage --time-period Start=$(date -d '30 days ago' +%Y-%m-%d),End=$(date +%Y-%m-%d) \
  --granularity MONTHLY --metrics UnblendedCost \
  --group-by Type=DIMENSION,Key=SERVICE
```

The usual causes, in order of likelihood:

1. A warehouse is not suspending. `SHOW WAREHOUSES` and check `auto_suspend`;
   a long-running query holds it open regardless.
2. A backfill ran with `airflow_parallelism` tasks at once. Each is a Fargate
   task billed per second.

On the Snowflake side, `ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY` attributes
credits per warehouse — which is why there are three rather than one.

### Tearing an environment down

```bash
make destroy ENV=nonprod
```

Prod refuses: `allow_destructive_operations = false` puts deletion protection on
RDS and the load balancer, `force_destroy = false` on the buckets, and the
Makefile target checks the environment name. Removing those protections has to
be deliberate.

Snowflake objects are destroyed with the rest. The `SNAPSHOTS` schema **cannot
be rebuilt** — the advertising API has no change log, so its history exists
nowhere else. Clone or export it first if it matters:

```sql
CREATE DATABASE NONPROD_KEEP CLONE NONPROD;
```

### What is deliberately not automated

| Thing | Why |
| --- | --- |
| Metabase's Snowflake connection | Terraform would hold the private key in state |
| The GHCR pull token | A token Terraform can read is a token in state |
| The real value of every placeholder secret | Same reason; `set-secret.sh` is the other half |
| `SVC_TERRAFORM` itself | Terraform cannot create the user it connects as |
| Prod apply approval | The point of a required reviewer is that it is a person |
