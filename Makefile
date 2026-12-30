# Developer entry points.
#
# Anything touching a real environment goes through the workflows, not this
# file: `make plan ENV=prod` exists for reading, and an apply to prod is
# the "Apply prod" workflow, started by hand.
SHELL := /bin/bash
.DEFAULT_GOAL := help

ENV ?= nonprod
ENV_DIR := envs/$(ENV)
TF := terraform
KEYS := .keys

# For the Lambda that forwards alarms. CI passes the same value from a GitHub secret.
export TF_VAR_discord_webhook_url ?= $(or $(shell cat $(KEYS)/discord_webhook_url 2>/dev/null),replace-me)

.PHONY: help
help: ## Show this help
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "  Set ENV=nonprod (default) or ENV=prod for the env-specific targets."

# --- checks that need nothing ------------------------------------------------

.PHONY: fmt
fmt: ## Format every .tf file
	$(TF) fmt -recursive

.PHONY: fmt-check
fmt-check: ## Fail if anything is unformatted
	$(TF) fmt -check -recursive -diff

.PHONY: validate
validate: ## Validate every root and every module
	@set -euo pipefail; \
	for directory in bootstrap local envs/nonprod envs/prod modules/*/; do \
		printf '==> %s\n' "$$directory"; \
		$(TF) -chdir="$$directory" init -backend=false -input=false >/dev/null; \
		$(TF) -chdir="$$directory" validate; \
	done

.PHONY: lint
lint: ## tflint over every module and root
	tflint --init
	tflint --recursive --format compact --minimum-failure-severity=warning

.PHONY: security
security: ## checkov over the modules and the environment roots
	checkov --config-file .checkov.yml

.PHONY: check
check: fmt-check validate ## Every check that needs no tooling beyond Terraform

.PHONY: check-all
check-all: fmt-check validate lint security ## Everything CI runs

# --- local, against Floci ------------------------------------------------------

.PHONY: local-apply
local-apply: ## Apply the local configuration against Floci
	cd local && $(TF) init -input=false && $(TF) apply -auto-approve \
		-replace=module.ingestion_task.aws_ecs_task_definition.this \
		-replace=module.dbt_task.aws_ecs_task_definition.this

.PHONY: local-destroy
local-destroy: ## Destroy the local configuration
	cd local && $(TF) destroy -auto-approve

# --- real environments -----------------------------------------------------------

.PHONY: init
init: ## terraform init for $(ENV); needs $(ENV_DIR)/backend.hcl
	@test -f $(ENV_DIR)/backend.hcl \
		|| { echo "Copy $(ENV_DIR)/backend.hcl.example to backend.hcl and fill it in."; exit 1; }
	cd $(ENV_DIR) && $(TF) init -input=false -backend-config=backend.hcl

.PHONY: plan
plan: ## terraform plan for $(ENV)
	cd $(ENV_DIR) && $(TF) plan -input=false -lock-timeout=5m

.PHONY: apply
apply: ## terraform apply for $(ENV). Prefer the workflow.
	cd $(ENV_DIR) && $(TF) apply -input=false -lock-timeout=5m

.PHONY: output
output: ## Show $(ENV)'s outputs
	cd $(ENV_DIR) && $(TF) output

.PHONY: destroy
destroy: ## terraform destroy for $(ENV). Refuses prod.
	@test "$(ENV)" != "prod" || { echo "Not prod. Remove the protections deliberately first."; exit 1; }
	cd $(ENV_DIR) && $(TF) destroy -input=false -lock-timeout=5m

# --- one-time and operational -------------------------------------------------

.PHONY: bootstrap
bootstrap: ## Create the state bucket and the OIDC provider. Once per account.
	cd bootstrap && $(TF) init -input=false && $(TF) apply -input=false

.PHONY: keys
keys: ## Generate the Snowflake key pairs and print what to paste where
	./scripts/make-keypair.sh

.PHONY: secrets
secrets: ## Fill $(ENV)'s secrets from .keys/, after the apply that created them
	@for name in dlt dbt metabase; do \
		./scripts/set-secret.sh $(ENV) snowflake-$$name-private-key $(KEYS)/snowflake_$${name}_key.p8 || exit 1; \
	done
	@./scripts/set-secret.sh $(ENV) discord-webhook-url $(KEYS)/discord_webhook_url
	@./scripts/set-secret.sh $(ENV) ghcr/pull $(KEYS)/ghcr.json

.PHONY: airflow-init
airflow-init: ## Create the databases and migrate Airflow's schema in $(ENV)
	./scripts/run-task.sh $(ENV) $(ENV)-airflow-init

.PHONY: db
db: ## Open psql on $(ENV)'s private database, through SSM
	@./scripts/db.sh $(ENV)

.PHONY: tunnel
tunnel: ## Keep a local port open to $(ENV)'s database, for DBeaver
	@./scripts/db.sh $(ENV) --tunnel

.PHONY: db-password
db-password: ## Print $(ENV)'s database password
	@./scripts/db.sh $(ENV) --password

.PHONY: wake
wake: ## Start or restart $(ENV)'s services, and wait until they are ready
	@./scripts/power.sh $(ENV) wake

.PHONY: sleep
sleep: ## Stop $(ENV)'s services until `make wake` (not prod)
	@./scripts/power.sh $(ENV) sleep

.PHONY: ingest
ingest: ## Run the CDC pipeline in $(ENV) now, instead of waiting for the schedule
	@# The first run creates the publication and slot and lands the initial
	@# snapshot by itself; there is no separate bootstrap step.
	./scripts/run-task.sh $(ENV) $(ENV)-ingestion dataplatform ingest-app-db

.PHONY: urls
urls: ## Print where the UIs are
	@cd $(ENV_DIR) && $(TF) output -raw airflow_url && echo && $(TF) output -raw metabase_url && echo

.PHONY: clean
clean: ## Remove the .terraform caches and plan files
	find . -type d -name .terraform -prune -print0 | xargs -0 --no-run-if-empty rm -rf
	find . -type f \( -name tfplan -o -name plan.txt \) -delete
