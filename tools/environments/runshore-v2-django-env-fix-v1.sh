#!/usr/bin/env bash
# =============================================================================
# runshore-v2-django-env-fix-v1.sh
# RUN ON: Mac (any Terminal).
#
# Problem: Django Start fails with
#   "Required RunShore environment variable is missing: DJANGO_DB_ENGINE".
#   setup-django-postgres.sh creates application/.env with passwords only;
#   settings.py also needs DJANGO_DB_ENGINE / NAME / USER / HOST / PORT.
# Fix: setup-django-postgres.sh adds any of those five keys that are missing or
#   empty (postgresql, django, django, 127.0.0.1, 5433 -- the values it already
#   uses). Existing values are never changed; passwords are never displayed.
#
# Safety: checks the script is the reviewed version (SHA-256), backs it up,
#   checks bash syntax and restores the backup if that fails. Idempotent.
#   Then asks before starting Django. No git, no Docker changes.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
SETUP="$REPO/apps/django/setup/setup-django-postgres.sh"
ORIG_SHA="8a001527dbe1332d714c0426153254085882edaf5053b8dd1f7f00883482de14"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/django-env-fix-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/django-env-fix-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-django.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
sha()  { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -c1-64; else sha256sum "$1" | cut -c1-64; fi; }
finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then echo; echo "=== FAILED (exit $rc): restoring backup ==="; cp -p "$BACKUP/setup-django-postgres.sh" "$SETUP" && echo "Backup restored."; fi
  rm -rf "$WORK"; echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT

cat > "$WORK/block.sh" <<'RS_EOF_BLOCK'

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
RS_EOF_BLOCK

step "1. Check (read only)"
[ -f "$SETUP" ] || { echo "STOP: $SETUP not found."; exit 1; }
run git -C "$REPO" status --short -- apps/django
if grep -q "runshore-django-env-v1" "$SETUP"; then
  echo "Already applied to setup-django-postgres.sh."
else
  cur="$(sha "$SETUP")"
  [ "$cur" = "$ORIG_SHA" ] || { echo "STOP: setup-django-postgres.sh differs from the reviewed version (${cur:0:12}). Nothing written. Send me this output."; exit 1; }
  echo "setup-django-postgres.sh is the reviewed version."
  echo
  read -r -p "Patch setup-django-postgres.sh (add missing connection keys to .env)? (Type y and Enter. Do not paste other commands while this waits.) " ans
  [ "$ans" = "y" ] || { echo "Cancelled. Nothing changed."; exit 0; }

  step "2. Backup"
  run mkdir -p "$BACKUP"
  run cp -p "$SETUP" "$BACKUP/setup-django-postgres.sh"

  step "3. Apply"
  APPLIED=1
  echo "+ insert the connection-key block after: chmod 600 \"\$ENV_FILE\""
  python3 - "$SETUP" "$WORK/block.sh" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text(); block = pathlib.Path(sys.argv[2]).read_text()
anchor = 'chmod 600 "$ENV_FILE"\n\nDB_PASSWORD="$(read_credential DJANGO_DB_PASSWORD)"'
assert s.count(anchor) == 1, "anchor not found exactly once"
s = s.replace(anchor, 'chmod 600 "$ENV_FILE"\n' + block + '\nDB_PASSWORD="$(read_credential DJANGO_DB_PASSWORD)"')
p.write_text(s)
print("  inserted")
PY
  run bash -n "$SETUP"
  ( cd "$REPO" && run git diff --check -- apps/django/setup/setup-django-postgres.sh )
  APPLIED=0
  echo "Rollback: cp -p \"$BACKUP/setup-django-postgres.sh\" \"$SETUP\""
fi

step "4. Start Django (uses the patched setup)"
read -r -p "Start Django now (runshore_apps.sh start django)? (Type y and Enter. Do not paste other commands while this waits.) " ans2
if [ "$ans2" = "y" ]; then
  ( cd "$REPO" && RUNSHORE_NO_BROWSER=1 run bash apps/runshore_apps.sh start django ) && rc=0 || rc=$?
  echo
  echo "application/.env key names now (values never shown):"
  cut -d= -f1 "$REPO/apps/django/application/.env" | sed 's/^/  /'
  [ "$rc" = 0 ] && echo "RESULT: patch applied, Django started. Nothing committed." || { echo "RESULT: patch applied, Django start FAILED (exit $rc). Send me this output."; exit "$rc"; }
else
  echo "RESULT: patch applied. Start Django from DEMO > Apps when ready. Nothing committed."
fi
