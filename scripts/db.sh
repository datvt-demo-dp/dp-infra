#!/usr/bin/env bash
# Reaches an environment's application database, through SSM: a psql prompt, or a
# tunnel that stays open for DBeaver.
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
  cat >&2 <<USAGE
usage: db.sh <environment> [psql arguments]   a prompt, or e.g. -c 'select count(*) from app.users'
       db.sh <environment> --tunnel           keep a local port open, for DBeaver
       db.sh <environment> --password         print the database password
USAGE
  exit 2
}
shift
mode="${1:-}"

# The secret's name ends in a random suffix, so it is looked up by prefix.
master_secret() {
  local arn
  arn=$(aws secretsmanager list-secrets \
    --filters "Key=name,Values=${ENVIRONMENT}/rds/master" --query 'SecretList[0].ARN' --output text)
  aws secretsmanager get-secret-value --secret-id "$arn" --query SecretString --output text
}

if [[ "$mode" == --password ]]; then
  master_secret | jq -r .password
  exit
fi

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

secret=$(master_secret)

if [[ "$mode" == --tunnel ]]; then
  # Fixed, so that a saved DBeaver connection keeps working.
  case "$ENVIRONMENT" in prod) port=15433 ;; *) port=15432 ;; esac
else
  port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
fi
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
trap 'exit 130' INT TERM

for _ in $(seq 1 30); do
  grep -q "Waiting for connections" "$log" && break
  kill -0 "$tunnel" 2>/dev/null || break
  sleep 1
done
grep -q "Waiting for connections" "$log" || { echo "The tunnel did not open:" >&2; cat "$log" >&2; exit 1; }

if [[ "$mode" == --tunnel ]]; then
  cat <<INFO
The tunnel to ${ENVIRONMENT} is open. In DBeaver, a PostgreSQL connection with:

  host      localhost
  port      ${port}
  database  $(jq -r .dbname <<<"$secret")
  user      $(jq -r .username <<<"$secret")
  password  make db-password ENV=${ENVIRONMENT}
  SSL       mode "require", on the SSL tab

Leave this running. Ctrl+C closes it.
INFO
  wait "$tunnel"
  exit
fi

PGPASSWORD=$(jq -r .password <<<"$secret") PGSSLMODE=require \
  psql -h 127.0.0.1 -p "$port" -U "$(jq -r .username <<<"$secret")" -d "$(jq -r .dbname <<<"$secret")" "$@"
