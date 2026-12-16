#!/usr/bin/env bash
# Writes the real value into a secret Terraform seeded with a placeholder.
#
# Terraform creates each secret and seeds it with "replace-me", then ignores
# changes to the value. That keeps the real credentials out of Terraform state,
# which is not an encrypted secret store however carefully the bucket is
# configured. This is the other half of that arrangement.
set -euo pipefail

usage() {
  cat >&2 <<USAGE
usage: set-secret.sh <environment> <secret-name> [file]

  environment   nonprod | prod
  secret-name   as listed by: terraform output secrets_to_populate
  file          read the value from this file; otherwise read stdin

examples:
  ./scripts/set-secret.sh nonprod snowflake-dbt-private-key .keys/snowflake_dbt_key.p8
  echo 'https://discord.com/api/webhooks/...' | ./scripts/set-secret.sh nonprod discord-webhook-url
USAGE
  exit 2
}

ENVIRONMENT="${1:-}"
SECRET_NAME="${2:-}"
SOURCE_FILE="${3:-}"
[[ -n "$ENVIRONMENT" && -n "$SECRET_NAME" ]] || usage

command -v aws >/dev/null || { echo "the aws CLI is required" >&2; exit 1; }

# The secrets carry a random suffix from `name_prefix`, so the exact name has
# to be looked up rather than assumed.
secret_id=$(aws secretsmanager list-secrets \
  --filters "Key=name,Values=${ENVIRONMENT}/${SECRET_NAME}" \
  --query 'SecretList[0].ARN' --output text)

if [[ -z "$secret_id" || "$secret_id" == "None" ]]; then
  echo "No secret matching ${ENVIRONMENT}/${SECRET_NAME}." >&2
  echo "Run 'terraform output secrets_to_populate' in envs/${ENVIRONMENT} to see the names." >&2
  exit 1
fi

if [[ -n "$SOURCE_FILE" ]]; then
  [[ -f "$SOURCE_FILE" ]] || { echo "No such file: ${SOURCE_FILE}" >&2; exit 1; }
  # --secret-string file:// keeps the value off the process command line, where
  # anybody with `ps` could read it.
  aws secretsmanager put-secret-value \
    --secret-id "$secret_id" \
    --secret-string "file://${SOURCE_FILE}" \
    --query 'VersionId' --output text >/dev/null
else
  value=$(cat)
  [[ -n "$value" ]] || { echo "Nothing on stdin." >&2; exit 1; }
  tmp=$(mktemp)
  trap 'rm -f "$tmp"' EXIT
  chmod 600 "$tmp"
  printf '%s' "$value" > "$tmp"
  aws secretsmanager put-secret-value \
    --secret-id "$secret_id" \
    --secret-string "file://${tmp}" \
    --query 'VersionId' --output text >/dev/null
fi

echo "Set ${ENVIRONMENT}/${SECRET_NAME}."
echo "Restart anything already running that reads it: a secret is injected at"
echo "container start, so a running task still holds the old value."
