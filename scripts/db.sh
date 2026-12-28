#!/usr/bin/env bash
# Opens psql on an environment's application database, through SSM.
#
# RDS is private and there is no bastion. The session goes through the running
# airflow-core task, which may already reach the database: ECS Exec's agent
# forwards a local port to RDS, so nothing is opened to the internet and every
# session is recorded in SSM's history under the caller's identity.
#
# Needs the aws CLI, session-manager-plugin, psql and jq.
set -euo pipefail

ENVIRONMENT="${1:-}"
[[ -n "$ENVIRONMENT" ]] || {
  echo "usage: db.sh <environment> [psql arguments]   e.g. db.sh nonprod -c 'select count(*) from app.users'" >&2
  exit 2
}
shift

for tool in aws session-manager-plugin psql jq; do
  command -v "$tool" >/dev/null || { echo "$tool is required." >&2; exit 1; }
done

CLUSTER="${ENVIRONMENT}-data-platform"

task_arn=$(aws ecs list-tasks --cluster "$CLUSTER" --service-name "${ENVIRONMENT}-airflow-core" \
  --desired-status RUNNING --query 'taskArns[0]' --output text)
[[ "$task_arn" != "None" ]] || {
  echo "No running ${ENVIRONMENT}-airflow-core task. Start it with: make wake ENV=${ENVIRONMENT}" >&2
  exit 1
}
runtime_id=$(aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$task_arn" \
  --query "tasks[0].containers[?name=='scheduler'].runtimeId | [0]" --output text)

# The secret's name ends in a random suffix, so it is looked up by prefix.
secret_arn=$(aws secretsmanager list-secrets \
  --filters "Key=name,Values=${ENVIRONMENT}/rds/master" --query 'SecretList[0].ARN' --output text)
secret=$(aws secretsmanager get-secret-value --secret-id "$secret_arn" --query SecretString --output text)

port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
log=$(mktemp)

# In its own process group, so that closing it also closes the plugin.
setsid aws ssm start-session \
  --target "ecs:${CLUSTER}_${task_arn##*/}_${runtime_id}" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters "$(jq -c --arg port "$port" \
    '{host: [.host], portNumber: [.port | tostring], localPortNumber: [$port]}' <<<"$secret")" \
  >"$log" 2>&1 </dev/null &
tunnel=$!
trap 'kill -- "-$tunnel" 2>/dev/null || true; rm -f "$log"' EXIT

for _ in $(seq 1 30); do
  grep -q "Waiting for connections" "$log" && break
  kill -0 "$tunnel" 2>/dev/null || break
  sleep 1
done
grep -q "Waiting for connections" "$log" || { echo "The tunnel did not open:" >&2; cat "$log" >&2; exit 1; }

PGPASSWORD=$(jq -r .password <<<"$secret") PGSSLMODE=require \
  psql -h 127.0.0.1 -p "$port" -U "$(jq -r .username <<<"$secret")" -d "$(jq -r .dbname <<<"$secret")" "$@"
