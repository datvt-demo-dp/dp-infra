#!/usr/bin/env bash
# Runs one of the environment's tasks by hand and tails its log.
#
# For the steps that happen once -- migrating Airflow's database, backfilling the
# simulated source -- and for reproducing a failed pipeline run without waiting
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
  ./scripts/run-task.sh nonprod nonprod-ingestion dataplatform ingest-app-db
  ./scripts/run-task.sh nonprod nonprod-appdb-seeder backfill --days 120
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
# to be supplied per run. Taken from the environment's tags rather than
# hardcoded, so this keeps working when the VPC is rebuilt.
vpc_id=$(aws ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=${ENVIRONMENT}-vpc" \
  --query 'Vpcs[0].VpcId' --output text)
[[ "$vpc_id" != "None" ]] || { echo "No VPC tagged ${ENVIRONMENT}-vpc." >&2; exit 1; }

subnets=$(aws ec2 describe-subnets \
  --filters "Name=vpc-id,Values=${vpc_id}" "Name=tag:Tier,Values=public" \
  --query 'Subnets[].SubnetId' --output text | tr '\t' ',')

security_group=$(aws ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=${vpc_id}" "Name=tag:Name,Values=${ENVIRONMENT}-service" \
  --query 'SecurityGroups[0].GroupId' --output text)

container=$(aws ecs describe-task-definition --task-definition "$FAMILY" \
  --query 'taskDefinition.containerDefinitions[0].name' --output text)

overrides='{}'
if [[ $# -gt 0 ]]; then
  overrides=$(jq -n --arg name "$container" --args '
    {containerOverrides: [{name: $name, command: $ARGS.positional}]}' "$@")
fi

echo "Starting ${FAMILY} in ${CLUSTER}..."
task_arn=$(aws ecs run-task \
  --cluster "$CLUSTER" \
  --task-definition "$FAMILY" \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[${subnets}],securityGroups=[${security_group}],assignPublicIp=ENABLED}" \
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
