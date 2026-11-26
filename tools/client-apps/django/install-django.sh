#!/usr/bin/env bash
#
# install-django.sh
#
# Install or verify the Python dependencies for the RunShore Django demo.
# All packages are installed inside application/venv, not macOS globally.
#

set -Eeuo pipefail

# Resolve application paths relative to this script.
DJANGO_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$DJANGO_DIR/application"
VENV_DIR="$APP_DIR/venv"
PYTHON="$VENV_DIR/bin/python"
REQUIREMENTS="$APP_DIR/requirements.txt"

# Create the application directory if it does not exist.
mkdir -p "$APP_DIR"

# Create an isolated Python environment if one does not already exist.
if [[ ! -x "$PYTHON" ]]; then
    echo "[INFO] Creating Django virtual environment."
    python3 -m venv "$VENV_DIR"
fi

# Install the pinned dependencies or confirm they are already installed.
echo "[INFO] Installing Django and PostgreSQL dependencies."
"$PYTHON" -m pip install \
    --disable-pip-version-check \
    -r "$REQUIREMENTS"

# Verify that Django and the PostgreSQL driver can both be imported.
"$PYTHON" -c 'import django, psycopg; print("Django:", django.get_version()); print("PostgreSQL driver:", psycopg.__version__)'

echo "[PASS] Django environment is ready."
