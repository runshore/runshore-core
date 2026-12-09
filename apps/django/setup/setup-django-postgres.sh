#!/usr/bin/env bash
#
# setup-django-postgres.sh
#
# Configure the Django demonstration to use RunShore PostgreSQL and start it.
# Run this script from any directory; paths are resolved from this file.
#
# What this script does:
#   1. Checks that the RunShore PostgreSQL primary is available.
#   2. Checks the Django virtual environment and project files.
#   3. Creates application/.env once, with private credentials.
#   4. Creates or updates the PostgreSQL role and database.
#   5. Configures Django to use the local PostgreSQL port-forward.
#   6. Starts the port-forward, applies migrations, creates the admin user and
#      loads the Customer Orders seed data (only what is missing).
#   7. Starts Django on 127.0.0.1:8001 and checks its admin login page.
#
# The database password is never sent to PostgreSQL as plain text. A separate
# helper creates the SCRAM-SHA-256 verifier that PostgreSQL stores for the role.
#
set -Eeuo pipefail

# ------------------------------------------------------------
# Locate the Django application and repository directories.
# ------------------------------------------------------------

# Find the directory containing this setup script.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Move one directory up from setup/ to the Django directory.
DJANGO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Locate the Django project and its virtual environment.
APP_DIR="$DJANGO_DIR/application"

# Locate Django-specific database configuration and helper scripts.
DATABASE_DIR="$DJANGO_DIR/database"

# Find the RunShore Git repository root.
REPO_DIR="${REPO:-$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)}"

# Django's isolated Python interpreter.
PYTHON="$APP_DIR/venv/bin/python"

# Django management command entry point.
MANAGE="$APP_DIR/manage.py"

# Main Django application settings.
SETTINGS="$APP_DIR/core/settings.py"

# Private application credentials.
ENV_FILE="$APP_DIR/.env"

# PostgreSQL SCRAM-SHA-256 verifier helper.
SCRAM_HELPER="$DATABASE_DIR/generate_scram_verifier.py"

# RunShore Kubernetes port-forward management utility.
KEEP_FORWARDING="$REPO_DIR/platform/lib/keep_forwarding.sh"

# runshore-db-relay-v1: kubectl port-forward arguments; socat relay on a k3s node, else kubectl.
DB_RELAY="$REPO_DIR/platform/lib/db_relay.sh"

# ---------------------------------------------------------------------------
# RunShore service settings. Keep these values together for easy maintenance.
# ---------------------------------------------------------------------------

KUBE_CONTEXT="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || echo minikube)}"
POSTGRES_NAMESPACE="postgres"
POSTGRES_CLUSTER="platform-postgres"
POSTGRES_PRIMARY_SELECTOR="cnpg.io/cluster=$POSTGRES_CLUSTER,role=primary"
POSTGRES_SERVICE="$POSTGRES_CLUSTER-rw"
POSTGRES_PORT=5433
POSTGRES_SERVICE_PORT=5432
DJANGO_PORT=8001
DATABASE_NAME="django"
DATABASE_ROLE="django"
ADMIN_USERNAME="admin"
ADMIN_EMAIL="admin@example.com"

# Store process IDs and logs outside the repository, in the user's home folder.
RUN_STATE="$HOME/.runshore-apps"
DATABASE_FORWARD_LOG="$RUN_STATE/django-db-forward.log"
DJANGO_APP_LOG="$RUN_STATE/django-app.log"

# Keep a timestamped setup report with the other client-app reports
# (apps/runtime/reports, git-ignored) -- not in Downloads.
REPORT_DIR="$(cd "$DJANGO_DIR/.." && pwd)/runtime/reports"
mkdir -p "$RUN_STATE" "$REPORT_DIR"
REPORT_FILE="$REPORT_DIR/setup-django-postgres_$(date '+%Y%m%d_%H%M%S').txt"
exec > >(tee -a "$REPORT_FILE") 2>&1

# ---------------------------------------------------------------------------
# Small helper functions. Each function performs one clearly named task.
# ---------------------------------------------------------------------------

stop() {
    echo "[STOP] $*" >&2
    exit 1
}

check_command() {
    command -v "$1" >/dev/null 2>&1 || stop "Required command not found: $1"
}

# Return the PID listening on a TCP port, or an empty string if none is open.
listener_pid() {
    lsof -nP -iTCP:"$1" -sTCP:LISTEN -t 2>/dev/null | head -n 1 || true
}

# Return the command line belonging to a process ID.
process_command() {
    ps -o command= -p "$1" 2>/dev/null || true
}

# Read one key from the private KEY=value file without printing its value.
read_credential() {
    local key="$1"
    sed -n "s/^${key}=//p" "$ENV_FILE" | head -n 1
}

# Run psql inside the current PostgreSQL primary pod.
psql_on_primary() {
    kubectl --context "$KUBE_CONTEXT" exec -i \
        -n "$POSTGRES_NAMESPACE" "$POSTGRES_PRIMARY_POD" \
        -c postgres -- \
        psql -U postgres -v ON_ERROR_STOP=1 -qAt "$@"
}

# ---------------------------------------------------------------------------
# Stage 1: Check tools, application files and the active PostgreSQL primary.
# ---------------------------------------------------------------------------

echo "== RunShore Django/PostgreSQL setup =="
echo "Application directory: $APP_DIR"
echo "Kubernetes context:    $KUBE_CONTEXT"

for tool in kubectl python3 git lsof ps curl openssl; do
    check_command "$tool"
done

# runshore-apps-context: a fresh clone has no venv (gitignored): create it instead of stopping
if [[ ! -x "$PYTHON" ]]; then
    echo "+ bash $APP_DIR/../install-django.sh   (Python environment missing: creating it)"
    bash "$APP_DIR/../install-django.sh" || stop "install-django.sh failed (above). On Ubuntu it needs: sudo apt-get install -y python3-venv"
fi
[[ -x "$PYTHON" ]] || stop "Django Python environment not found after install-django.sh."
[[ -f "$MANAGE" ]] || stop "Django project not found. Run create-project-django.sh first."
[[ -f "$SETTINGS" ]] || stop "Django settings file not found: $SETTINGS"
[[ -f "$KEEP_FORWARDING" ]] || stop "Port-forward keeper not found: $KEEP_FORWARDING"
[[ -f "$DB_RELAY" ]] || stop "Database relay not found: $DB_RELAY"
[[ -f "$SCRAM_HELPER" ]] || stop "SCRAM helper not found: $SCRAM_HELPER"

# Confirm that Django and psycopg import before interacting with the database.
"$PYTHON" -c 'import django, psycopg; print("Django:", django.get_version()); print("psycopg:", psycopg.__version__)'

echo
echo "[1/7] Checking the RunShore PostgreSQL primary."
POSTGRES_PRIMARY_POD="$(kubectl --context "$KUBE_CONTEXT" get pods \
    -n "$POSTGRES_NAMESPACE" \
    -l "$POSTGRES_PRIMARY_SELECTOR" \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"

[[ -n "$POSTGRES_PRIMARY_POD" ]] || stop \
    "No PostgreSQL primary found. Deploy the RunShore PostgreSQL cluster, then retry."
echo "[OK] PostgreSQL primary: $POSTGRES_PRIMARY_POD"

# ---------------------------------------------------------------------------
# Stage 2: Create credentials once and restrict access to the .env file.
# ---------------------------------------------------------------------------

echo
echo "[2/7] Checking application credentials."

if [[ ! -f "$ENV_FILE" ]]; then
    # Create strong random values. The restrictive umask prevents other local
    # users from reading the file while it is being created.
    umask 077
    {
        printf 'DJANGO_DB_PASSWORD=%s\n' "$(openssl rand -hex 32)"
        printf 'DJANGO_ADMIN_PASSWORD=%s\n' "$(openssl rand -hex 32)"
        printf 'DJANGO_SECRET_KEY=%s\n' "$(openssl rand -hex 48)"
    } > "$ENV_FILE"
    echo "[OK] Created new application credentials. Values are not displayed."
else
    echo "[OK] Reusing existing application credentials."
fi

# Keep the credential file private even when it already existed.
chmod 600 "$ENV_FILE"

# runshore-django-env-v1: settings.py also needs the connection keys (ENGINE, NAME, USER,
# HOST, PORT). Add any that are missing or empty, from this script's own settings.
# An existing value is never changed; passwords are never displayed.
ensure_env_key() {
    local key="$1" value="$2" tmp
    if grep -q "^${key}=." "$ENV_FILE"; then
        return 0
    fi
    tmp="$(mktemp "${ENV_FILE}.tmp.XXXXXX")"
    grep -v "^${key}=" "$ENV_FILE" > "$tmp" || true
    if [[ -s "$tmp" && -n "$(tail -c 1 "$tmp")" ]]; then
        printf '\n' >> "$tmp"
    fi
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$ENV_FILE"
    echo "[OK] Added $key to application/.env."
}
ensure_env_key DJANGO_DB_ENGINE "django.db.backends.postgresql"
ensure_env_key DJANGO_DB_NAME "$DATABASE_NAME"
ensure_env_key DJANGO_DB_USER "$DATABASE_ROLE"
ensure_env_key DJANGO_DB_HOST "127.0.0.1"
ensure_env_key DJANGO_DB_PORT "$POSTGRES_PORT"

DB_PASSWORD="$(read_credential DJANGO_DB_PASSWORD)"
ADMIN_PASSWORD="$(read_credential DJANGO_ADMIN_PASSWORD)"
SECRET_KEY="$(read_credential DJANGO_SECRET_KEY)"

[[ -n "$DB_PASSWORD" ]] || stop "DJANGO_DB_PASSWORD is missing from $ENV_FILE"
[[ -n "$ADMIN_PASSWORD" ]] || stop "DJANGO_ADMIN_PASSWORD is missing from $ENV_FILE"
[[ -n "$SECRET_KEY" ]] || stop "DJANGO_SECRET_KEY is missing from $ENV_FILE"

# ---------------------------------------------------------------------------
# Stage 3: Generate a PostgreSQL SCRAM verifier and prepare the database.
# The helper reads the password from standard input, not command arguments.
# ---------------------------------------------------------------------------

echo
echo "[3/7] Preparing the PostgreSQL role and database."
SCRAM_VERIFIER="$(printf '%s' "$DB_PASSWORD" | python3 "$SCRAM_HELPER")"
[[ "$SCRAM_VERIFIER" == SCRAM-SHA-256\$* ]] || stop "SCRAM verifier generation failed."

# The SQL sent to PostgreSQL contains the SCRAM verifier, not the plain password.
# CREATE ROLE and CREATE DATABASE run only when the objects do not already exist.
psql_on_primary <<SQL
SELECT 'CREATE ROLE $DATABASE_ROLE LOGIN' \
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$DATABASE_ROLE')\gexec
ALTER ROLE $DATABASE_ROLE LOGIN PASSWORD '$SCRAM_VERIFIER';
SELECT 'CREATE DATABASE $DATABASE_NAME OWNER $DATABASE_ROLE' \
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = '$DATABASE_NAME')\gexec
SQL

echo "[OK] PostgreSQL role and database are ready."

# Clear password variables that are no longer needed in the shell.
unset DB_PASSWORD SCRAM_VERIFIER

# ---------------------------------------------------------------------------
# Stage 4: Configure Django to load credentials and use the local DB forward.
# Add the block only once, so rerunning this script does not duplicate settings.
# ---------------------------------------------------------------------------

echo
echo "[4/7] Checking Django PostgreSQL settings."

if grep -q 'RunShore PostgreSQL configuration' "$SETTINGS"; then
    echo "[OK] RunShore PostgreSQL settings already exist."
else
    cat >> "$SETTINGS" <<'PYTHON_SETTINGS'

# ---------------------------------------------------------------------------
# RunShore PostgreSQL configuration.
# Credentials are read from application/.env and are not stored in this file.
# ---------------------------------------------------------------------------
import os as _runshore_os

_RUNSHORE_ENV_FILE = BASE_DIR / ".env"
with _RUNSHORE_ENV_FILE.open(encoding="utf-8") as _env_file:
    for _env_line in _env_file:
        _env_line = _env_line.strip()
        if _env_line and not _env_line.startswith("#") and "=" in _env_line:
            _env_name, _env_value = _env_line.split("=", 1)
            _runshore_os.environ.setdefault(_env_name, _env_value)

SECRET_KEY = _runshore_os.environ["DJANGO_SECRET_KEY"]
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "django",
        "USER": "django",
        "PASSWORD": _runshore_os.environ["DJANGO_DB_PASSWORD"],
        "HOST": "127.0.0.1",
        "PORT": "5433",
    }
}
# End RunShore PostgreSQL configuration.
PYTHON_SETTINGS
    echo "[OK] Added RunShore PostgreSQL settings."
fi

# runshore-django-forward-v2: the PostgreSQL port-forward must run under its keeper, and
# PostgreSQL must answer, before every database step and before Django starts.
# The keeper (keep_forwarding.sh) restarts kubectl port-forward 3 s after it drops; a bare
# kubectl port-forward left over from an older run has no keeper and is replaced.
keeper_pids() {
    pgrep -f "keep_forwarding\.sh .*port-forward.*${POSTGRES_PORT}:${POSTGRES_SERVICE_PORT}" 2>/dev/null || true
}

db_answers() {
    if command -v pg_isready >/dev/null 2>&1; then
        pg_isready -q -h 127.0.0.1 -p "$POSTGRES_PORT" -t 2 >/dev/null 2>&1
    else
        (exec 3<>"/dev/tcp/127.0.0.1/$POSTGRES_PORT") 2>/dev/null
    fi
}

start_keeper() {
    echo "+ nohup bash $KEEP_FORWARDING bash $DB_RELAY --context $KUBE_CONTEXT port-forward -n $POSTGRES_NAMESPACE svc/$POSTGRES_SERVICE $POSTGRES_PORT:$POSTGRES_SERVICE_PORT --address 127.0.0.1 &"
    nohup bash "$KEEP_FORWARDING" bash "$DB_RELAY" \
        --context "$KUBE_CONTEXT" \
        port-forward -n "$POSTGRES_NAMESPACE" \
        "svc/$POSTGRES_SERVICE" \
        "$POSTGRES_PORT:$POSTGRES_SERVICE_PORT" \
        --address 127.0.0.1 \
        >> "$DATABASE_FORWARD_LOG" 2>&1 < /dev/null &
    echo "$!" > "$RUN_STATE/django-db-forward.pid"
    echo "[OK] Port-forward keeper started (PID $!)."
}

# Wait until the port is listening AND PostgreSQL answers (a PID alone proves nothing).
wait_db() {
    local i
    for i in $(seq 1 30); do
        if [[ -n "$(listener_pid "$POSTGRES_PORT")" ]] && db_answers; then
            return 0
        fi
        [[ "$i" == 1 ]] && echo "[INFO] Waiting for PostgreSQL on 127.0.0.1:$POSTGRES_PORT (port-forward restarting)."
        if [[ -z "$(keeper_pids)" ]]; then
            echo "[INFO] The port-forward keeper is not running: starting it."
            start_keeper
        fi
        sleep 1
    done
    tail -n 10 "$DATABASE_FORWARD_LOG" 2>/dev/null || true
    stop "PostgreSQL does not answer on 127.0.0.1:$POSTGRES_PORT after 30 s (port-forward log above)."
}

ensure_forward() {
    local keepers first extra f
    keepers="$(keeper_pids)"
    if [[ -n "$keepers" ]]; then
        first="$(head -n 1 <<< "$keepers")"
        # Only one keeper may own the port: stop any extra copies from older runs.
        for extra in $(tail -n +2 <<< "$keepers"); do
            echo "+ kill $extra   (extra port-forward keeper)"
            kill "$extra" 2>/dev/null || true
        done
        echo "$first" > "$RUN_STATE/django-db-forward.pid"
        echo "[OK] Port-forward keeper is running (PID $first)."
    else
        f="$(listener_pid "$POSTGRES_PORT")"
        if [[ -n "$f" ]]; then
            if process_command "$f" | grep -Eq "$POSTGRES_PORT:$POSTGRES_SERVICE_PORT|socat TCP-LISTEN:$POSTGRES_PORT,"; then
                echo "[INFO] Port $POSTGRES_PORT is held by an old port-forward with no keeper (PID $f): replacing it."
                echo "+ kill $f"
                kill "$f" 2>/dev/null || true
                sleep 1
            else
                stop "Port $POSTGRES_PORT is already used by another process (PID $f). It was not stopped."
            fi
        fi
        start_keeper
    fi
    wait_db
    echo "[OK] PostgreSQL answers on 127.0.0.1:$POSTGRES_PORT (port-forward PID $(listener_pid "$POSTGRES_PORT"))."
}

# ---------------------------------------------------------------------------
# Stage 5: Start or reuse the primary-aware PostgreSQL port-forward.
# ---------------------------------------------------------------------------

echo
echo "[5/7] Checking the PostgreSQL port-forward on 127.0.0.1:$POSTGRES_PORT."
ensure_forward

# ---------------------------------------------------------------------------
# Stage 6: Apply migrations and create the Django administrator if needed.
# ---------------------------------------------------------------------------

echo
echo "[6/7] Applying Django migrations, the administrator and the seed data."
wait_db
"$PYTHON" "$MANAGE" migrate --noinput

# Check for the administrator after migrations have created auth_user.
ADMIN_EXISTS="$(printf '%s\n' \
    "SELECT CASE WHEN EXISTS (SELECT 1 FROM auth_user WHERE username = '$ADMIN_USERNAME') THEN 1 ELSE 0 END;" \
    | psql_on_primary -d "$DATABASE_NAME")"

if [[ "$ADMIN_EXISTS" == "1" ]]; then
    echo "[OK] Django administrator '$ADMIN_USERNAME' already exists."
else
    # Supply the admin password through the environment; do not print it.
    echo "[INFO] Creating Django administrator '$ADMIN_USERNAME'."
    wait_db
    DJANGO_SUPERUSER_PASSWORD="$ADMIN_PASSWORD" \
        "$PYTHON" "$MANAGE" createsuperuser \
        --noinput \
        --username "$ADMIN_USERNAME" \
        --email "$ADMIN_EMAIL"
fi
unset ADMIN_PASSWORD SECRET_KEY

# Customer Orders seed data (3 customers, 4 products, 4 orders) that the workloads read.
# Idempotent: seed_customer_orders uses update_or_create, so a fresh PostgreSQL gets the
# rows and a rerun changes nothing. Workload orders (RSWL-..., RS-WORKLOAD-...) are not touched.
echo "[INFO] Loading the Customer Orders seed data (only what is missing)."
wait_db
"$PYTHON" "$MANAGE" seed_customer_orders
echo "[OK] Customer Orders seed data present."

# ---------------------------------------------------------------------------
# Stage 7: Start Django and verify that the admin login page responds.
# ---------------------------------------------------------------------------

echo
echo "[7/7] Starting Django on 127.0.0.1:$DJANGO_PORT."
APP_PID="$(listener_pid "$DJANGO_PORT")"

if [[ -n "$APP_PID" ]]; then
    if process_command "$APP_PID" | grep -Fq 'manage.py runserver'; then
        echo "[OK] Django is already running (PID $APP_PID)."
    else
        stop "Port $DJANGO_PORT is already used by another process (PID $APP_PID). It was not stopped."
    fi
else
    # Bind to loopback only; this is a local demonstration server.
    # Django checks the database before it listens; if the port-forward is restarting
    # at that moment it stops. Wait for PostgreSQL and try up to 3 times.
    for start_try in 1 2 3; do
        wait_db
        echo "+ nohup $PYTHON $MANAGE runserver 127.0.0.1:$DJANGO_PORT --noreload &"
        nohup "$PYTHON" "$MANAGE" runserver \
            "127.0.0.1:$DJANGO_PORT" --noreload \
            >> "$DJANGO_APP_LOG" 2>&1 < /dev/null &
        DJANGO_RUN_PID=$!
        echo "$DJANGO_RUN_PID" > "$RUN_STATE/django-app.pid"

        # Wait up to 15 seconds for Django to start listening (stop early if it exits).
        APP_PID=""
        for attempt in {1..30}; do
            APP_PID="$(listener_pid "$DJANGO_PORT")"
            [[ -n "$APP_PID" ]] && break
            kill -0 "$DJANGO_RUN_PID" 2>/dev/null || break
            sleep 0.5
        done
        [[ -n "$APP_PID" ]] && break
        echo "[INFO] Django stopped while starting (try $start_try of 3). Waiting for PostgreSQL and retrying."
    done
fi

# Confirm the admin login page is healthy before reporting success.
for attempt in {1..10}; do
    HTTP_STATUS="$(curl -s -o /dev/null --max-time 5 -w '%{http_code}' \
        "http://127.0.0.1:$DJANGO_PORT/admin/login/" || true)"
    [[ "$HTTP_STATUS" == "200" ]] && break
    sleep 1
done

if [[ "$HTTP_STATUS" != "200" ]]; then
    tail -n 20 "$DJANGO_APP_LOG" 2>/dev/null || true
    stop "Django admin login page returned HTTP $HTTP_STATUS, expected HTTP 200."
fi

# Count the tables in the application database as a final database check.
TABLE_COUNT="$(printf '%s\n' \
    "SELECT count(*) FROM pg_tables WHERE schemaname = 'public';" \
    | psql_on_primary -d "$DATABASE_NAME")"

echo
echo "[PASS] Django is responding with HTTP 200."
echo "[PASS] PostgreSQL database '$DATABASE_NAME' contains $TABLE_COUNT public tables."
echo "Application: http://127.0.0.1:$DJANGO_PORT/admin/"
echo "Username:    $ADMIN_USERNAME"
echo "Password:    stored in $ENV_FILE (DJANGO_ADMIN_PASSWORD)"
echo "Report:      $REPORT_FILE"
echo "App log:     $DJANGO_APP_LOG"
echo "DB log:      $DATABASE_FORWARD_LOG"
