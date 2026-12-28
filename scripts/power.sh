#!/usr/bin/env bash
# Starts or stops an environment's services outside its schedule.
#
# Only for an environment with `enable_scale_schedule`. The schedule itself is
# untouched, so its next start or stop still happens.
set -euo pipefail

ENVIRONMENT="${1:-}"
case "${2:-}" in
  wake) count=1 ;;
  sleep) count=0 ;;
  *) echo "usage: power.sh <environment> wake|sleep" >&2; exit 2 ;;
esac

CLUSTER="${ENVIRONMENT}-data-platform"
targets=$(aws application-autoscaling describe-scalable-targets --service-namespace ecs \
  --query "ScalableTargets[?starts_with(ResourceId, 'service/${CLUSTER}/')].ResourceId" --output text)
[[ -n "$targets" ]] || { echo "${ENVIRONMENT} has no scale schedule; its services are always on." >&2; exit 1; }

services=()
for target in $targets; do
  service="${target##*/}"
  services+=("$service")
  aws application-autoscaling register-scalable-target --service-namespace ecs \
    --resource-id "$target" --scalable-dimension ecs:service:DesiredCount \
    --min-capacity "$count" --max-capacity "$count" >/dev/null
  aws ecs update-service --cluster "$CLUSTER" --service "$service" --desired-count "$count" \
    --no-cli-pager >/dev/null
  echo "${service}: ${count}"
done

if [[ "$count" == 1 ]]; then
  echo "Waiting for the services to be ready (a few minutes)..."
  aws ecs wait services-stable --cluster "$CLUSTER" --services "${services[@]}"
  echo "Ready."
fi
