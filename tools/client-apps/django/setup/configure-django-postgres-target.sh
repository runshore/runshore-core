#!/usr/bin/env bash
#
# configure-django-postgres-target.sh
#
# Purpose:
#   Configure the Django application to connect to a selected PostgreSQL
#   database target using Django's standard DATABASES configuration.
#
# RunShore architecture:
#   Django runs on the Mac.
#   PostgreSQL runs inside the Minikube Kubernetes cluster.
#   A local port-forward provides the connection between them.
#
# Default PostgreSQL target:
#   Engine:   django.db.backends.postgresql
#   Database: django
#   User:     django
#   Host:     127.0.0.1
#   Port:     5433 (forwarded to PostgreSQL service port 5432)
#
# Configuration:
#   Database connection parameters are stored in application/.env.
#   The existing database password and Django secret key are preserved.
#
# Safety:
#   --dry-run is the default and makes no changes.
#   --apply backs up settings.py and .env before modifying either file.
#   The script does not create databases, delete data or run migrations.
#
# Usage:
#   bash tools/client-apps/django/setup/configure-django-postgres-target.sh
#
#   bash tools/client-apps/django/setup/configure-django-postgres-target.sh --apply
#
# To select another existing PostgreSQL target:
#   DJANGO_DB_NAME=mydatabase \
#   DJANGO_DB_USER=myuser \
#   DJANGO_DB_HOST=127.0.0.1 \
#   DJANGO_DB_PORT=5434 \
#   bash tools/client-apps/django/setup/configure-django-postgres-target.sh --apply
#
# Note:
#   The corresponding PostgreSQL service or port-forward must already
#   point to the selected target. The database and role must already exist.
#

set -Eeuo pipefail

# Restrict permissions on temporary files created by this script.
umask 077

# ---------------------------------------------------------------------------
# 1. Resolve the repository and Django application directories.
# ---------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DJANGO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$DJANGO_DIR/application"

REPO_DIR="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"

SETTINGS="$APP_DIR/core/settings.py"
ENV_FILE="$APP_DIR/.env"
MANAGE="$APP_DIR/manage.py"
PYTHON="$APP_DIR/venv/bin/python"

BACKUP_ROOT="$REPO_DIR/tools/client-apps/_refactor_backups"

# ---------------------------------------------------------------------------
# 2. Read the requested PostgreSQL target.
#
#    Environment variables allow a different existing PostgreSQL target
#    to be selected without editing this script.
#
#    Defaults preserve the currently working RunShore connection.
# ---------------------------------------------------------------------------

DB_ENGINE="${DJANGO_DB_ENGINE:-django.db.backends.postgresql}"
DB_NAME="${DJANGO_DB_NAME:-django}"
DB_USER="${DJANGO_DB_USER:-django}"
DB_HOST="${DJANGO_DB_HOST:-127.0.0.1}"
DB_PORT="${DJANGO_DB_PORT:-5433}"

MODE="${1:---dry-run}"

# This script configures PostgreSQL, not other database engines.
if [[ "$DB_ENGINE" != "django.db.backends.postgresql" ]]; then
    echo "[STOP] This script configures PostgreSQL only."
    echo "A different database engine requires its own Django backend and driver."
    exit 1
fi

# Accept only the documented execution modes.
case "$MODE" in
    --dry-run|--apply) ;;
    *)
        echo "Usage: $0 [--dry-run|--apply]" >&2
        exit 2
        ;;
esac

# Check that the connection parameters are present and valid.
[[ -n "$DB_NAME" ]] || { echo "[STOP] Database name is empty."; exit 1; }
[[ -n "$DB_USER" ]] || { echo "[STOP] Database user is empty."; exit 1; }
[[ -n "$DB_HOST" ]] || { echo "[STOP] Database host is empty."; exit 1; }
[[ "$DB_PORT" =~ ^[0-9]+$ ]] ||
    { echo "[STOP] Database port must be numeric."; exit 1; }

# ---------------------------------------------------------------------------
# 3. Check the existing Django installation and credentials.
#
#    Do not generate new credentials here. They were created by the
#    existing RunShore PostgreSQL setup process.
# ---------------------------------------------------------------------------

for file in "$SETTINGS" "$ENV_FILE" "$MANAGE"; do
    [[ -f "$file" ]] ||
        { echo "[STOP] Required file not found: $file"; exit 1; }
done

[[ -x "$PYTHON" ]] ||
    { echo "[STOP] Django virtual-environment Python not found."; exit 1; }

# Confirm both secret values exist without displaying either value.
grep -q '^DJANGO_SECRET_KEY=.' "$ENV_FILE" ||
    { echo "[STOP] DJANGO_SECRET_KEY is missing from .env."; exit 1; }

grep -q '^DJANGO_DB_PASSWORD=.' "$ENV_FILE" ||
    { echo "[STOP] DJANGO_DB_PASSWORD is missing from .env."; exit 1; }

echo "=================================================="
echo " Django PostgreSQL target configuration"
echo "=================================================="
echo "Mode:     $MODE"
echo "Engine:   $DB_ENGINE"
echo "Database: $DB_NAME"
echo "User:     $DB_USER"
echo "Host:     $DB_HOST"
echo "Port:     $DB_PORT"
echo "Password: retained from existing .env"
echo

if [[ "$MODE" == "--dry-run" ]]; then
    echo "[PASS] Preflight completed."
    echo "[INFO] No files have been changed."
    echo
    echo "Run with --apply to configure this target."
    exit 0
fi

# ---------------------------------------------------------------------------
# 4. Back up the existing Django settings and credentials.
#
#    The original files remain available for rollback.
#    The .env backup retains restrictive file permissions.
# ---------------------------------------------------------------------------

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="$BACKUP_ROOT/django-db-target-$TIMESTAMP"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

cp -p "$SETTINGS" "$BACKUP_DIR/settings.py"
cp -p "$ENV_FILE" "$BACKUP_DIR/.env"
chmod 600 "$BACKUP_DIR/.env"

echo "[OK] Configuration backups created:"
echo "     $BACKUP_DIR"

# ---------------------------------------------------------------------------
# 5. Update individual database settings in application/.env.
#
#    Existing unrelated entries, including DJANGO_SECRET_KEY and
#    DJANGO_DB_PASSWORD, are preserved.
#
#    Each target parameter is replaced once. Missing parameters are added.
# ---------------------------------------------------------------------------

update_env_value() {
    local key="$1"
    local value="$2"
    local temporary_file

    temporary_file="$(mktemp "${ENV_FILE}.tmp.XXXXXX")"

    awk -v key="$key" -v value="$value" '
        BEGIN {
            prefix = key "="
            updated = 0
        }

        index($0, prefix) == 1 {
            if (!updated) {
                print prefix value
                updated = 1
            }
            next
        }

        { print }

        END {
            if (!updated) {
                print prefix value
            }
        }
    ' "$ENV_FILE" > "$temporary_file"

    chmod 600 "$temporary_file"
    mv "$temporary_file" "$ENV_FILE"
}

# Store the selected connection parameters without exposing credentials.
update_env_value "DJANGO_DB_ENGINE" "$DB_ENGINE"
update_env_value "DJANGO_DB_NAME" "$DB_NAME"
update_env_value "DJANGO_DB_USER" "$DB_USER"
update_env_value "DJANGO_DB_HOST" "$DB_HOST"
update_env_value "DJANGO_DB_PORT" "$DB_PORT"

chmod 600 "$ENV_FILE"

echo "[OK] PostgreSQL target parameters saved in application/.env."

# ---------------------------------------------------------------------------
# 6. Remove the obsolete SQLite configuration and replace the old
#    hard-coded PostgreSQL section with one environment-driven DATABASES
#    definition.
#
#    Django requires a default database configuration.
#    This application uses one selected PostgreSQL target at a time.
# ---------------------------------------------------------------------------

SETTINGS_TEMP="$(mktemp "${SETTINGS}.tmp.XXXXXX")"

# Retain the existing Django settings, excluding:
#   a. The original SQLite database section.
#   b. The old RunShore PostgreSQL configuration at the end of the file.
#
# The existing password validation, middleware, templates, URLs and
# other Django settings are left unchanged.
awk '
    /^# Database$/ {
        removing_sqlite = 1
        next
    }

    removing_sqlite && /^# Password validation$/ {
        removing_sqlite = 0
        print
        next
    }

    removing_sqlite {
        next
    }

    /^# RunShore PostgreSQL configuration\.$/ {
        exit
    }

    { print }
' "$SETTINGS" > "$SETTINGS_TEMP"

# Add one documented database configuration at the end of settings.py.
cat >> "$SETTINGS_TEMP" <<'PY'

# ---------------------------------------------------------------------------
# RunShore PostgreSQL database configuration.
#
# The connection target is defined in application/.env.
# This keeps database endpoints and credentials out of application code.
#
# To change the PostgreSQL target, update:
#   DJANGO_DB_NAME
#   DJANGO_DB_USER
#   DJANGO_DB_PASSWORD
#   DJANGO_DB_HOST
#   DJANGO_DB_PORT
#
# DJANGO_DB_ENGINE identifies the Django database backend.
# PostgreSQL requires the psycopg driver.
# ---------------------------------------------------------------------------

import os as _runshore_os

# Load the private application environment file.
# setdefault preserves environment variables explicitly supplied by the
# process that starts Django.
_RUNSHORE_ENV_FILE = BASE_DIR / ".env"

if not _RUNSHORE_ENV_FILE.is_file():
    raise RuntimeError("RunShore Django application/.env file is missing.")

with _RUNSHORE_ENV_FILE.open(encoding="utf-8") as _env_file:
    for _env_line in _env_file:
        _env_line = _env_line.strip()

        if _env_line and not _env_line.startswith("#") and "=" in _env_line:
            _env_name, _env_value = _env_line.split("=", 1)
            _runshore_os.environ.setdefault(_env_name, _env_value)


# Fail clearly when a required database setting is missing.
def _runshore_required_env(name):
    value = _runshore_os.environ.get(name)

    if not value:
        raise RuntimeError(
            f"Required RunShore environment variable is missing: {name}"
        )

    return value


# Configure the single default database target for this Django application.
DATABASES = {
    "default": {
        "ENGINE": _runshore_required_env("DJANGO_DB_ENGINE"),
        "NAME": _runshore_required_env("DJANGO_DB_NAME"),
        "USER": _runshore_required_env("DJANGO_DB_USER"),
        "PASSWORD": _runshore_required_env("DJANGO_DB_PASSWORD"),
        "HOST": _runshore_required_env("DJANGO_DB_HOST"),
        "PORT": _runshore_required_env("DJANGO_DB_PORT"),
    }
}

# End RunShore PostgreSQL database configuration.
PY

# Retain conventional read permissions on the Python settings file.
chmod 644 "$SETTINGS_TEMP"
mv "$SETTINGS_TEMP" "$SETTINGS"

echo "[OK] Django settings.py updated."

# ---------------------------------------------------------------------------
# 7. Validate the new configuration before declaring success.
#
#    These checks:
#      - Confirm there is only one DATABASES declaration.
#      - Compile settings.py to check Python syntax.
#      - Check that the selected TCP endpoint is reachable.
#      - Ask Django to open a real database connection.
#
#    This stage does not run migrations or change database contents.
# ---------------------------------------------------------------------------

DATABASE_BLOCKS="$(grep -c '^DATABASES = {' "$SETTINGS" || true)"

if [[ "$DATABASE_BLOCKS" -ne 1 ]]; then
    echo "[STOP] Expected exactly one DATABASES declaration."
    echo "[INFO] Original settings backup: $BACKUP_DIR/settings.py"
    exit 1
fi

"$PYTHON" -m py_compile "$SETTINGS"

echo "[OK] Django settings Python syntax is valid."

# Verify the configured PostgreSQL endpoint is accepting TCP connections.
"$PYTHON" - "$DB_HOST" "$DB_PORT" <<'PY'
import socket
import sys

host = sys.argv[1]
port = int(sys.argv[2])

try:
    with socket.create_connection((host, port), timeout=5):
        print(f"[OK] TCP endpoint is reachable: {host}:{port}")
except OSError as exc:
    print(f"[STOP] Cannot reach PostgreSQL endpoint {host}:{port}: {exc}")
    sys.exit(1)
PY

# Verify Django can authenticate and open a database connection.
# The output deliberately excludes the password.
"$PYTHON" "$MANAGE" shell -c '
from django.db import connection

connection.ensure_connection()

print("[PASS] Django connected to PostgreSQL.")
print("        Database:", connection.settings_dict["NAME"])
print("        Host:", connection.settings_dict["HOST"])
print("        Port:", connection.settings_dict["PORT"])

connection.close()
'

echo
echo "=================================================="
echo "[PASS] Django PostgreSQL target configured."
echo "=================================================="
echo "Backup: $BACKUP_DIR"
echo
echo "No database migrations or data changes were made."
