# Developer entry points.
#
# Anything touching a real environment goes through the workflows, not this
# file: `make plan ENV=prod` exists for reading, and an apply to prod happens on
# a merge to main with a required reviewer.
SHELL := /bin/bash
.DEFAULT_GOAL := help

ENV ?= nonprod
ENV_DIR := envs/$(ENV)
TF := terraform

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

.PHONY: local-up
local-up: ## Start Floci
	docker run -d --name dp-floci \
		-p 4566:4566 \
		-v /var/run/docker.sock:/var/run/docker.sock \
		floci/floci:2.7.0
	@echo "Waiting for Floci..."
	@for attempt in $$(seq 1 30); do \
		curl -sf http://localhost:4566/_localstack/health >/dev/null && break; \
		sleep 2; \
	done
	@curl -sf http://localhost:4566/_localstack/health >/dev/null \
		&& echo "Floci is up on :4566" \
		|| { echo "Floci did not come up"; exit 1; }

.PHONY: local-down
local-down: ## Stop and remove Floci
	-docker rm -f dp-floci

.PHONY: local-apply
local-apply: ## Apply the local configuration against Floci
	cd local && $(TF) init -input=false && $(TF) apply -auto-approve \
		-replace=module.ingestion_task.aws_ecs_task_definition.this \
		-replace=module.dbt_task.aws_ecs_task_definition.this

.PHONY: local-destroy
local-destroy: ## Destroy the local configuration
	cd local && $(TF) destroy -auto-approve

.PHONY: local
local: local-up local-apply ## Start Floci and apply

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

.PHONY: airflow-init
airflow-init: ## Create the databases and migrate Airflow's schema in $(ENV)
	./scripts/run-task.sh $(ENV) $(ENV)-airflow-init

.PHONY: seed
seed: ## Generate source activity in $(ENV) by hand (nothing schedules it)
	./scripts/run-task.sh $(ENV) $(ENV)-appdb-seeder run --rounds 1 --signups 40

.PHONY: backfill
backfill: ## Create the application schema and 120 days of history in $(ENV)
	./scripts/run-task.sh $(ENV) $(ENV)-appdb-seeder backfill --days 120 --signups-per-day 40

.PHONY: ingest
ingest: ## Run the CDC pipeline in $(ENV) now, instead of waiting for the schedule
	@# The first run creates the publication and slot and lands the initial
	@# snapshot by itself; there is no separate bootstrap step.
	./scripts/run-task.sh $(ENV) $(ENV)-ingestion ingest-app-db

.PHONY: urls
urls: ## Print where the UIs are
	@cd $(ENV_DIR) && $(TF) output -raw airflow_url && echo && $(TF) output -raw metabase_url && echo

.PHONY: clean
clean: ## Remove the .terraform caches and plan files
	find . -type d -name .terraform -prune -print0 | xargs -0 --no-run-if-empty rm -rf
	find . -type f \( -name tfplan -o -name plan.txt \) -delete
