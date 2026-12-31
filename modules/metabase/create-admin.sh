# Claims Metabase's admin account on its first start. Does nothing on later ones.
# Runs in the Metabase task, so it reaches Metabase on localhost.
set -eu
url=http://localhost:3000

# A first start runs migrations, which takes minutes. Checked every second, to
# leave as little time as possible for anybody else to claim the account.
tries=0
until curl -fsS "$url/api/health" >/dev/null 2>&1; do
  tries=$((tries + 1))
  if [ "$tries" -ge 1200 ]; then
    echo "Metabase did not start in time" >&2
    exit 1
  fi
  sleep 1
done

properties=$(curl -fsS "$url/api/session/properties")
case "$properties" in
  *'"has-user-setup":true'*)
    echo "Metabase already has an admin"
    exit 0
    ;;
esac

token=$(printf '%s' "$properties" | sed -n 's/.*"setup-token":"\([^"]*\)".*/\1/p')

# On stdin, so the password is not in the process list.
curl -fsS -o /dev/null -H 'Content-Type: application/json' --data @- "$url/api/setup" <<JSON
{
  "token": "$token",
  "user": {
    "email": "$ADMIN_EMAIL",
    "password": "$ADMIN_PASSWORD",
    "first_name": "Platform",
    "last_name": "Admin",
    "site_name": "$SITE_NAME"
  },
  "prefs": {"site_name": "$SITE_NAME", "allow_tracking": false}
}
JSON
echo "Created the Metabase admin $ADMIN_EMAIL"
