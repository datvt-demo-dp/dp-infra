#!/usr/bin/env bash
# Starts or stops an environment's services by hand. `wake` also restarts what is
# already running, which is how a service picks up a changed secret.
#
# They otherwise run all the time, and a stopped environment stays stopped until
# `wake`: Terraform ignores the desired count. RDS keeps writing WAL while
# Airflow is down, so sleeping for more than about five hours invalidates the
# replication slot. Sleeping also sets off the airflow-core-not-running alarm,
# which clears after `wake`.
set -euo pipefail

ENVIRONMENT="${1:-}"
case "${2:-}" in
  wake) count=1 ;;
  sleep) count=0 ;;
  *) echo "usage: power.sh <environment> wake|sleep" >&2; exit 2 ;;
esac

if [[ "$ENVIRONMENT" == prod && "$count" == 0 ]]; then
  echo "Refusing to stop prod: a scheduler that is off cannot catch up a missed run." >&2
  exit 1
fi

CLUSTER="${ENVIRONMENT}-data-platform"
arns=$(aws ecs list-services --cluster "$CLUSTER" --query 'serviceArns[]' --output text)
[[ -n "$arns" && "$arns" != "None" ]] || { echo "${CLUSTER} has no services." >&2; exit 1; }

restart=()
[[ "$count" == 0 ]] || restart=(--force-new-deployment)

services=()
for arn in $arns; do
  service="${arn##*/}"
  services+=("$service")
  aws ecs update-service --cluster "$CLUSTER" --service "$service" --desired-count "$count" \
    "${restart[@]}" \
    --no-cli-pager >/dev/null
  echo "${service}: ${count}"
done

if [[ "$count" == 1 ]]; then
  echo "Waiting for the services to be ready (a few minutes)..."
  aws ecs wait services-stable --cluster "$CLUSTER" --services "${services[@]}"
  echo "Ready."
fi
