#!/usr/bin/env bash
# Runs one of the environment's tasks by hand and tails its log.
#
# For the steps that happen once -- migrating Airflow's database -- and for reproducing a failed pipeline run without waiting
# for the schedule.
#
# There is no replication bootstrap in that list any more: the first
# `ingest-app-db` run creates the publication and the slot and lands the initial
# snapshot itself.
set -euo pipefail

usage() {
  cat >&2 <<USAGE
usage: run-task.sh <environment> <task-family> [command...]

examples:
  ./scripts/run-task.sh nonprod nonprod-airflow-init
  ./scripts/run-task.sh nonprod nonprod-ingest-app-db dataplatform ingest-app-db
  ./scripts/run-task.sh nonprod nonprod-dbt-runner dbt build --select state:modified+
USAGE
  exit 2
}

ENVIRONMENT="${1:-}"
FAMILY="${2:-}"
[[ -n "$ENVIRONMENT" && -n "$FAMILY" ]] || usage
shift 2

CLUSTER="${ENVIRONMENT}-data-platform"

# The task's own network configuration is not in the task definition, so it has
# to be supplied per run. Airflow's own service already has the right one.
network=$(aws ecs describe-services --cluster "$CLUSTER" \
  --services "${ENVIRONMENT}-airflow-core" \
  --query 'services[0].networkConfiguration' --output json)
[[ "$network" != "null" ]] || { echo "No ${ENVIRONMENT}-airflow-core service." >&2; exit 1; }

container=$(aws ecs describe-task-definition --task-definition "$FAMILY" \
  --query 'taskDefinition.containerDefinitions[0].name' --output text)

overrides='{}'
if [[ $# -gt 0 ]]; then
  # The `--` keeps jq from reading the command's own options, like --select.
  overrides=$(jq -n --arg name "$container" '
    {containerOverrides: [{name: $name, command: $ARGS.positional}]}' --args -- "$@")
fi

echo "Starting ${FAMILY} in ${CLUSTER}..."
task_arn=$(aws ecs run-task \
  --cluster "$CLUSTER" \
  --task-definition "$FAMILY" \
  --launch-type FARGATE \
  --network-configuration "$network" \
  --overrides "$overrides" \
  --query 'tasks[0].taskArn' --output text)

task_id="${task_arn##*/}"
echo "Task ${task_id}. Waiting..."

aws ecs wait tasks-stopped --cluster "$CLUSTER" --tasks "$task_arn"

exit_code=$(aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$task_arn" \
  --query "tasks[0].containers[?name=='${container}'].exitCode | [0]" --output text)
reason=$(aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$task_arn" \
  --query 'tasks[0].stoppedReason' --output text)

echo
echo "=== log ========================================================"
aws logs get-log-events \
  --log-group-name "/aws/ecs/${ENVIRONMENT}-data-platform" \
  --log-stream-name "ecs/${container}/${task_id}" \
  --query 'events[].message' --output text 2>/dev/null || echo "(no log stream yet)"

echo
echo "=== result ====================================================="
echo "exit code: ${exit_code}"
echo "reason:    ${reason}"

[[ "$exit_code" == "0" ]] || exit 1
