#!/usr/bin/env bash
# Generates the RSA key pairs the Snowflake service users authenticate with.
#
# Snowflake has been phasing out single-factor password authentication for
# service users, and a password in a secret store is in any case replayable by
# anybody who reads it. A key pair means the private half only ever exists in
# the task that uses it.
#
# Writes to ./.keys, which is gitignored. Prints the public key in exactly the
# shape Terraform and Snowflake want: the base64 body, no BEGIN/END lines and no
# newlines. Pasting a whole PEM instead fails with a notably unhelpful error.
set -euo pipefail

KEY_DIR="${KEY_DIR:-./.keys}"
USERS=("terraform" "dlt" "dbt" "metabase")

command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }

mkdir -p "$KEY_DIR"
chmod 700 "$KEY_DIR"

for user in "${USERS[@]}"; do
  private="${KEY_DIR}/snowflake_${user}_key.p8"
  public="${KEY_DIR}/snowflake_${user}_key.pub"

  if [[ -f "$private" ]]; then
    echo "==> ${user}: key already exists, leaving it alone"
  else
    echo "==> ${user}: generating"
    # PKCS#8, unencrypted. Snowflake accepts an encrypted key, but the
    # passphrase would then be a second secret to inject into every task for no
    # gain: the private key is already injected from Secrets Manager.
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 \
      -out "$private" -outform PEM >/dev/null 2>&1
    openssl rsa -in "$private" -pubout -out "$public" >/dev/null 2>&1
    chmod 600 "$private"
  fi
done

echo
echo "Private keys are in ${KEY_DIR}. They are gitignored; keep them, and keep"
echo "them off anything shared."
echo
echo "=== terraform.tfvars ==========================================="
for user in dlt dbt metabase; do
  body=$(grep -v -- "-----" "${KEY_DIR}/snowflake_${user}_key.pub" | tr -d '\n')
  printf 'snowflake_%s_public_key = "%s"\n\n' "$user" "$body"
done

echo "=== Snowflake, as ACCOUNTADMIN ================================="
echo "-- Run this once, before the first terraform apply, so that the user"
echo "-- Terraform itself connects as exists and has a key."
terraform_body=$(grep -v -- "-----" "${KEY_DIR}/snowflake_terraform_key.pub" | tr -d '\n')
cat <<SQL
CREATE USER IF NOT EXISTS SVC_TERRAFORM
  TYPE = SERVICE
  COMMENT = 'Terraform manages this account''s data platform objects';
ALTER USER SVC_TERRAFORM SET RSA_PUBLIC_KEY = '${terraform_body}';
GRANT ROLE ACCOUNTADMIN TO USER SVC_TERRAFORM;
SQL

echo
echo "=== GitHub secrets ============================================="
echo "The private keys go in these, whole, including the BEGIN/END lines:"
echo
printf '  infra repo      SNOWFLAKE_TERRAFORM_PRIVATE_KEY  <- %s\n' "${KEY_DIR}/snowflake_terraform_key.p8"
printf '  dbt repo        DBT_SNOWFLAKE_PRIVATE_KEY        <- %s\n' "${KEY_DIR}/snowflake_dbt_key.p8"
echo
echo "And into Secrets Manager, once each environment exists:"
printf '  ./scripts/set-secret.sh nonprod snowflake-dlt-private-key %s\n' "${KEY_DIR}/snowflake_dlt_key.p8"
printf '  ./scripts/set-secret.sh nonprod snowflake-dbt-private-key %s\n' "${KEY_DIR}/snowflake_dbt_key.p8"
printf '  ./scripts/set-secret.sh nonprod snowflake-metabase-private-key %s\n' "${KEY_DIR}/snowflake_metabase_key.p8"
