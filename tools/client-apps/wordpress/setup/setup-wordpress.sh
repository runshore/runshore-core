
#!/usr/bin/env bash
#
# setup-wordpress.sh
#
# Prepare and start the RunShore WordPress demonstration.
#
# Responsibilities:
#   1. Verify the Minikube MySQL deployment and required tools.
#   2. Stop any existing WordPress demo processes cleanly.
#   3. Establish the MySQL port-forward using the RunShore keeper.
#   4. Retrieve the MySQL root password from the Kubernetes Secret.
#   5. Create or update the wordpress_demo database and application user.
#   6. Back up and securely configure wp-config.php.
#   7. Start WordPress through the existing RunShore application launcher, and
#      complete the WordPress installation if it is not installed yet (a fresh
#      MySQL): administrator 'admin', password kept in ~/.runshore-apps/wordpress-admin.env.
#   8. Verify the HTTP response (not the install page) and open the browser.
#
# Passwords are generated or retrieved securely and never printed.
# No existing WordPress tables are dropped.

set -Eeuo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

REPO="$HOME/platforrm-db-ob-release_v1"
APPS="$REPO/tools/client-apps"
WP_DIR="$APPS/wordpress/application"
LAUNCHER="$APPS/runshore_apps.sh"
KEEPER="$REPO/platform/lib/keep_forwarding.sh"

CTX="${KUBE_CONTEXT:-minikube}"
NAMESPACE="mysql"
MYSQL_SERVICE="pxc-db-haproxy"
MYSQL_SECRET="pxc-db-secrets"
MYSQL_SECRET_KEY="root"

DB_NAME="wordpress_demo"
DB_USER="wordpress_demo"
DB_HOST="127.0.0.1:3307"

LOCAL_PORT=3307
WP_PORT=8088
WP_URL="http://127.0.0.1:$WP_PORT/"

STATE="$HOME/.runshore-apps"
LOG="$STATE/wordpress-setup.log"
BACKUPS="$HOME/Downloads/runshore_backups"

mkdir -p "$STATE" "$BACKUPS"
chmod 700 "$STATE" "$BACKUPS"

# ---------------------------------------------------------------------------
# Basic validation
# ---------------------------------------------------------------------------

stop() {
    echo "[STOP] $*"
    exit 1
}

for tool in kubectl mysql python3 php curl lsof; do
    command -v "$tool" >/dev/null 2>&1 ||
        stop "Required command not found: $tool"
done

[[ -d "$WP_DIR" ]] || stop "WordPress directory not found: $WP_DIR"
[[ -f "$WP_DIR/wp-load.php" ]] || stop "WordPress core is incomplete."
[[ -f "$WP_DIR/wp-config.php" ]] || stop "wp-config.php not found."
[[ -f "$LAUNCHER" ]] || stop "RunShore application launcher not found."
[[ -f "$KEEPER" ]] || stop "RunShore forwarding keeper not found."

kubectl --context "$CTX" get svc "$MYSQL_SERVICE" \
    -n "$NAMESPACE" >/dev/null 2>&1 ||
    stop "MySQL service is not deployed. Deploy MySQL through RunShore first."

echo "=================================================="
echo " RunShore WordPress preparation"
echo "=================================================="
echo "WordPress directory: $WP_DIR"
echo "Database:            $DB_NAME"
echo "MySQL endpoint:      $DB_HOST"
echo "WordPress URL:       $WP_URL"

# ---------------------------------------------------------------------------
# Stop the existing WordPress processes cleanly.
# This uses the existing launcher rather than killing unrelated processes.
# ---------------------------------------------------------------------------

echo
echo "[1/7] Stopping any existing WordPress demo processes."

bash "$LAUNCHER" stop wordpress || stop "Could not stop existing WordPress processes."

# ---------------------------------------------------------------------------
# Establish the MySQL port-forward using the existing keeper.
# ---------------------------------------------------------------------------

echo
echo "[2/7] Starting the MySQL port-forward."

if ! lsof -nP -iTCP:"$LOCAL_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    python3 - "$STATE/wordpress-db-forward.log" "$KEEPER" "$CTX" \
        "$NAMESPACE" "$MYSQL_SERVICE" "$LOCAL_PORT" <<'PY'
import subprocess
import sys

log, keeper, context, namespace, service, port = sys.argv[1:]

# Detach the forwarding keeper so it survives closure of this Terminal.
with open(log, "ab") as output:
    process = subprocess.Popen(
        [
            "bash", keeper,
            "kubectl", "--context", context,
            "port-forward",
            "-n", namespace,
            f"svc/{service}",
            f"{port}:3306",
            "--address", "127.0.0.1"
        ],
        stdin=subprocess.DEVNULL,
        stdout=output,
        stderr=subprocess.STDOUT,
        close_fds=True,
        start_new_session=True
    )
    print(process.pid)
PY
fi

# Wait for the local MySQL forwarding port to become available.
for attempt in $(seq 1 30); do
    if lsof -nP -iTCP:"$LOCAL_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

lsof -nP -iTCP:"$LOCAL_PORT" -sTCP:LISTEN >/dev/null 2>&1 ||
    stop "MySQL port-forward did not start. Check $STATE/wordpress-db-forward.log."

echo "[OK] MySQL port-forward is listening."

# ---------------------------------------------------------------------------
# Retrieve the root password from the Kubernetes Secret.
# The decoded value is held in a shell variable and is never printed.
# ---------------------------------------------------------------------------

echo
echo "[3/7] Retrieving MySQL administrator credentials."

ROOT_B64="$(kubectl --context "$CTX" get secret "$MYSQL_SECRET" \
    -n "$NAMESPACE" -o "jsonpath={.data.$MYSQL_SECRET_KEY}")" ||
    stop "Unable to retrieve MySQL credentials."

[[ -n "$ROOT_B64" ]] || stop "MySQL root credential is missing from the Secret."

MYSQL_ROOT_PASSWORD="$(
    printf '%s' "$ROOT_B64" |
    python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode(), end="")'
)"

[[ -n "$MYSQL_ROOT_PASSWORD" ]] || stop "Decoded MySQL root password is empty."

# Keep the password out of the MySQL command-line arguments.
# --no-defaults: ignore ~/.my.cnf and other option files, whose password
# would otherwise override MYSQL_PWD (proven cause of root access denied).
export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"

mysql_admin() {
    mysql --no-defaults --protocol=TCP \
        -h 127.0.0.1 \
        -P "$LOCAL_PORT" \
        -u root \
        --connect-timeout=10 \
        "$@"
}

mysql_admin -Nse "SELECT 1;" >/dev/null ||
    stop "MySQL administrator authentication failed. No database changes made."

echo "[OK] MySQL administrator authentication succeeded."

# ---------------------------------------------------------------------------
# Create the application database and user.
# The generated password contains hexadecimal characters only, making its
# use in this SQL statement unambiguous.
# Existing database tables are preserved.
# ---------------------------------------------------------------------------

echo
echo "[4/7] Preparing the WordPress database and user."

APP_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"

mysql_admin <<SQL
CREATE DATABASE IF NOT EXISTS \`$DB_NAME\`
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

CREATE USER IF NOT EXISTS '$DB_USER'@'%'
    IDENTIFIED BY '$APP_PASSWORD';

ALTER USER '$DB_USER'@'%'
    IDENTIFIED BY '$APP_PASSWORD';

GRANT ALL PRIVILEGES ON \`$DB_NAME\`.*
    TO '$DB_USER'@'%';

FLUSH PRIVILEGES;
SQL

# Verify the application account can connect and access its database.
MYSQL_PWD="$APP_PASSWORD" mysql --no-defaults \
    --protocol=TCP -h 127.0.0.1 -P "$LOCAL_PORT" \
    -u "$DB_USER" "$DB_NAME" \
    -Nse "SELECT DATABASE();" |
    grep -qx "$DB_NAME" ||
    stop "WordPress application database verification failed."

echo "[OK] Database and application user verified."

# ---------------------------------------------------------------------------
# Back up and update WordPress configuration.
# The previous configuration is retained in the backup directory.
# ---------------------------------------------------------------------------

echo
echo "[5/7] Updating WordPress configuration."

CONFIG_BACKUP="$BACKUPS/wp-config-$(date +%Y%m%d-%H%M%S).php"

cp -p "$WP_DIR/wp-config.php" "$CONFIG_BACKUP"
chmod 600 "$CONFIG_BACKUP"

export WP_CONFIG="$WP_DIR/wp-config.php"
export WP_DB_PASSWORD="$APP_PASSWORD"

python3 <<'PY'
import os
import re
from pathlib import Path

# Read the existing configuration without displaying its credentials.
path = Path(os.environ["WP_CONFIG"])
content = path.read_text()

settings = {
    "DB_NAME": os.environ.get("WP_DB_NAME", "wordpress_demo"),
    "DB_USER": "wordpress_demo",
    "DB_PASSWORD": os.environ["WP_DB_PASSWORD"],
    "DB_HOST": "127.0.0.1:3307",
}

# Replace exactly one definition of each required database setting.
for name, value in settings.items():
    pattern = (
        r"(define\s*\(\s*['\"]" + re.escape(name) +
        r"['\"]\s*,\s*)['\"][^'\"]*['\"](\s*\);)"
    )
    replacement = lambda match, v=value: match.group(1) + repr(v) + match.group(2)
    content, count = re.subn(pattern, replacement, content)

    if count != 1:
        raise SystemExit(
            f"STOP: Expected exactly one {name} definition; found {count}."
        )

# Write the updated configuration and restrict access to its owner.
path.write_text(content)
path.chmod(0o600)

print("WordPress database configuration updated securely.")
PY

echo "[OK] Configuration backup: $CONFIG_BACKUP"
echo "[OK] wp-config.php permissions set to 600."

unset MYSQL_PWD MYSQL_ROOT_PASSWORD ROOT_B64 APP_PASSWORD WP_DB_PASSWORD

# ---------------------------------------------------------------------------
# dbplat-client-apps-live: the RunShore live-refresh must-use plugin, so the site's
# pages update by themselves while the workload runs. Installed on every run.
# ---------------------------------------------------------------------------
mkdir -p "$WP_DIR/wp-content/mu-plugins"
install -m 644 "$APPS/wordpress/setup/runshore-live-refresh.php" "$WP_DIR/wp-content/mu-plugins/runshore-live-refresh.php"
echo "[OK] Live refresh installed: wp-content/mu-plugins/runshore-live-refresh.php"

# ---------------------------------------------------------------------------
# Start WordPress using the existing RunShore launcher.
# ---------------------------------------------------------------------------

echo
echo "[6/7] Starting WordPress through the RunShore launcher."

if ! bash "$LAUNCHER" start wordpress; then
    echo "[FAIL] The RunShore launcher reported a WordPress startup failure."
    echo "PHP log: $STATE/wordpress-php.log"
    exit 1
fi

# ---------------------------------------------------------------------------
# Complete the WordPress installation if it is not installed yet (a fresh MySQL),
# so the site opens on its home page, not on the install form. Same as the form at
# wp-admin/install.php, done by wordpress/setup/wp_install.php. The administrator
# password is kept in ~/.runshore-apps/wordpress-admin.env (0600, outside the web
# folder), passed in the environment, and never printed. An installed site is left as it is.
# ---------------------------------------------------------------------------

echo
echo "[INFO] Completing the WordPress installation (only if it is not installed yet)."
WP_ADMIN_FILE="$STATE/wordpress-admin.env"
WP_ADMIN_NEW=0
WP_ADMIN_PASSWORD=""
[[ -f "$WP_ADMIN_FILE" ]] && WP_ADMIN_PASSWORD="$(sed -n 's/^WP_ADMIN_PASSWORD=//p' "$WP_ADMIN_FILE" | tail -1)"
[[ -f "$WP_ADMIN_FILE" ]] && chmod 600 "$WP_ADMIN_FILE"
if [[ -z "$WP_ADMIN_PASSWORD" ]]; then
    WP_ADMIN_PASSWORD="$(openssl rand -hex 16)"
    ( umask 077; printf 'WP_ADMIN_USER=admin\nWP_ADMIN_PASSWORD=%s\n' "$WP_ADMIN_PASSWORD" > "$WP_ADMIN_FILE" )
    WP_ADMIN_NEW=1
fi
INSTALL_RESULT="$(WP_ADMIN_PASSWORD="$WP_ADMIN_PASSWORD" php "$APPS/wordpress/setup/wp_install.php" \
    "$WP_DIR" "${WP_URL%/}" "RunShore WordPress" admin admin@runshore.test 2>&1 | tail -1)"
unset WP_ADMIN_PASSWORD
case "$INSTALL_RESULT" in
    ALREADY_INSTALLED)
        # a password made just now was never used: do not keep it
        [[ "$WP_ADMIN_NEW" == 1 ]] && rm -f "$WP_ADMIN_FILE"
        echo "[OK] WordPress is already installed (administrator left as it is)." ;;
    INSTALLED*)
        echo "[OK] WordPress installed: administrator 'admin', password in $WP_ADMIN_FILE (not shown)." ;;
    *)
        [[ "$WP_ADMIN_NEW" == 1 ]] && rm -f "$WP_ADMIN_FILE"
        echo "[FAIL] The WordPress installation did not complete: $INSTALL_RESULT"
        exit 1 ;;
esac

# ---------------------------------------------------------------------------
# dbplat-wp-no-defaults: remove WordPress's own sample content (Sample Page, "Hello world!" and
# its comment) so the demo site starts empty; anything renamed or added by a person stays.
# ---------------------------------------------------------------------------
echo "[INFO] Removing WordPress's sample content (only the untouched originals)."
echo "[OK] $(php "$APPS/wordpress/setup/remove_defaults.php" "$WP_DIR" 2>&1 | tail -1)"

# ---------------------------------------------------------------------------
# Verify the HTTP response before opening the browser.
# ---------------------------------------------------------------------------

echo
echo "[7/7] Verifying WordPress HTTP response."

HTTP_CODE="000"

for attempt in $(seq 1 20); do
    HTTP_CODE="$(curl -sS -o /dev/null -m 5 -w '%{http_code}' "$WP_URL" || true)"

    case "$HTTP_CODE" in
        2*|3*) break ;;
    esac

    sleep 1
done

# A redirect to the install form means WordPress is not installed: that is not a pass.
if [[ "$(curl -sS -o /dev/null -m 5 -w '%{redirect_url}' "$WP_URL" 2>/dev/null || true)" == *"/wp-admin/install.php"* ]]; then
    echo "[FAIL] WordPress redirects to wp-admin/install.php -- it is not installed."
    exit 1
fi

case "$HTTP_CODE" in
    2*|3*)
        echo "[PASS] WordPress responded with HTTP $HTTP_CODE."
        echo "[OK] Opening $WP_URL"
        open "$WP_URL"
        ;;
    *)
        echo "[FAIL] WordPress returned HTTP $HTTP_CODE."
        echo "PHP log: $STATE/wordpress-php.log"
        echo "No browser opened."
        exit 1
        ;;
esac

echo
echo "=================================================="
echo " RunShore WordPress preparation completed"
echo "=================================================="
echo "URL: $WP_URL"
echo "Database: $DB_NAME"
echo "Application credentials are stored in wp-config.php."
echo "Administrator: admin (password in $STATE/wordpress-admin.env when this script installed WordPress)."
echo "No passwords have been printed."

