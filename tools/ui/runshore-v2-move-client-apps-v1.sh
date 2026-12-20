#!/usr/bin/env bash
# =============================================================================
# runshore-v2-move-client-apps-v1.sh
# RUN ON: Mac (any Terminal). Operator script (lives in tools/, not shipped).
#
# Why: tools/ is for the operator only; customers never get it. The Apps tab
#   (backend + frontend) runs the client apps from tools/client-apps, so the
#   product depends on tools/. Decision of 14 Nov: the apps live in apps/.
#
# What it does
#   1. Stops the client apps if any are running (asks first).
#   2. Moves tools/client-apps -> apps (everything, including untracked files).
#      The one operator fix script inside it goes to tools/environments/.
#   3. Updates every reference to tools/client-apps: the apps' own scripts, the
#      backend (client_apps.go + test), the frontend (Apps tab), the Sybase
#      deploy comments, .gitignore, tools/repo-sync.sh, the docs and the Ask AI
#      knowledge notes (docs/reference/knowledge/client-apps/). docs/history is
#      left as written (a record of the time).
#   4. Fixes the scripts that work out the repo root by depth (one level less
#      now) and the old hard-coded $HOME/platforrm-db-ob-release_v1 defaults.
#   5. Updates the old path inside the apps' saved state (~/.runshore-apps).
#      The state stays in ~/.runshore-apps for now (a separate later step).
#   6. Validates: no reference left, bash -n / py_compile on every edited
#      script, frontend build, go vet + the client-app Go tests.
#      Any failure -> everything is put back as it was (automatic rollback).
#   7. Rebuilds Django's virtual environment (asks first): a venv does not
#      survive being moved.
#
# Safety: backup of every edited file + the state, and a ROLLBACK.sh, in
#   logs/backups/move-client-apps-<time>/. Idempotent: a second run sees the
#   move is done and only re-validates. No git commands that change anything,
#   no commit, Docker untouched. Output logged and copied to the clipboard.
# After it: restart your "npm run dev" (the backend runs as go run and keeps
#   the old path until restarted), then start the apps from the Apps tab.
# =============================================================================
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
OLD="tools/client-apps"
NEW="apps"
STATE="$HOME/.runshore-apps"
FIXSCRIPT="runshore-v2-django-env-fix-v1.sh"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/move-client-apps-$TS"
LOGDIR="$REPO/logs/ui-changes"
LOG="$LOGDIR/move-client-apps-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-moveapps.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1

run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }

# Files that mention the old path: everything except history, logs, runtime
# output, git and generated/vendored folders.
find_refs() {
  local base="$1"
  ( cd "$REPO" && grep -rIl "$OLD" . \
      --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=venv --exclude-dir=.venv \
      --exclude-dir=target --exclude-dir=vendor --exclude-dir=logs --exclude-dir=runtime \
      --exclude-dir=dist --exclude-dir=__pycache__ 2>/dev/null \
    | sed 's#^\./##' | grep -vE '^docs/history/' | grep -vE "^tools/ui/" | grep -vE "^${base}/runtime/" || true )
}

rollback() {
  echo "+ rollback: put everything back as it was"
  cd "$REPO"
  if [ -d "$NEW" ] && [ ! -e "$OLD" ]; then echo "+ mv $NEW $OLD"; mv "$NEW" "$OLD"; fi
  if [ -f "tools/environments/$FIXSCRIPT" ] && [ -f "$BACKUP/FIXSCRIPT_MOVED" ]; then
    echo "+ mv tools/environments/$FIXSCRIPT $OLD/"; mv "tools/environments/$FIXSCRIPT" "$OLD/"
  fi
  [ -f "$BACKUP/edited-files.tar" ] && { echo "+ tar -xf edited-files.tar (original contents)"; tar -xf "$BACKUP/edited-files.tar" -C "$REPO"; }
  [ -f "$BACKUP/state.tar" ] && { echo "+ tar -xf state.tar (app state)"; tar -xf "$BACKUP/state.tar" -C "$HOME"; }
  echo "Rolled back. The repo is as it was before this script."
}

finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then
    echo; echo "=== FAILED (exit $rc): automatic rollback ==="
    rollback || echo "Rollback hit a problem: run bash \"$BACKUP/ROLLBACK.sh\""
  fi
  rm -rf "$WORK"
  echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT

validate() {
  local fail=0
  echo "+ leftover check: grep for '$OLD' (outside docs/history, logs, runtime, tools/ui)"
  local left; left="$(find_refs "$NEW")"
  if [ -n "$left" ]; then echo "  still referring to $OLD:"; echo "$left" | sed 's/^/    /'; fail=1; else echo "  none left"; fi
  echo "+ bash -n on every edited shell script"
  while IFS= read -r f; do
    case "$f" in *.sh) bash -n "$REPO/$f" || { echo "  syntax error: $f"; fail=1; } ;; esac
  done < "$WORK/edited-new.txt"
  echo "+ python3 py_compile on every edited Python file"
  while IFS= read -r f; do
    case "$f" in *.py) python3 -m py_compile "$REPO/$f" || { echo "  error: $f"; fail=1; } ;; esac
  done < "$WORK/edited-new.txt"
  [ "$fail" = 0 ] || return 1
  ( cd "$REPO/ui/frontend" && run npm run build ) || return 1
  if [ "${RS_SKIP_GO:-0}" = "1" ]; then
    echo "+ go checks skipped (RS_SKIP_GO=1, test machines only)"
  else
    ( cd "$REPO/ui/backend" && run go vet ./routes/ && run go test -count=1 -run 'ClientApp' ./routes/ ) || return 1
  fi
}

# ----------------------------------------------------------------------------
step "1. Preflight (read only)"
echo "Repo: $REPO"
cd "$REPO"
run git branch --show-current || true
run git log -1 --oneline || true
for c in python3 node npm grep tar; do command -v "$c" >/dev/null || { echo "STOP: $c not found."; exit 1; }; done
[ "${RS_SKIP_GO:-0}" = "1" ] || command -v go >/dev/null || { echo "STOP: go not found (needed for the backend checks)."; exit 1; }

if [ -d "$NEW" ] && [ ! -e "$OLD" ]; then
  echo "Already moved: $NEW exists and $OLD does not. Re-validating only."
  ( cd "$REPO" && find "$NEW" -type f \( -name '*.sh' -o -name '*.py' \) -not -path '*/node_modules/*' -not -path '*/venv/*' -not -path '*/application/*' -not -path '*/runtime/*' ) > "$WORK/edited-new.txt"
  validate && echo && echo "RESULT: already moved, validation OK. Nothing changed." && exit 0
  echo "RESULT: already moved, but validation FAILED. Send me this output."; exit 1
fi
[ -d "$OLD" ] || { echo "STOP: $OLD not found."; exit 1; }
[ ! -e "$NEW" ] || { echo "STOP: both $OLD and $NEW exist. Nothing changed. Send me this output."; exit 1; }

echo
echo "+ are any client apps running? (PID files in $STATE, and the app ports)"
RUNNING=""
if [ -d "$STATE" ]; then
  for p in "$STATE"/*.pid; do
    [ -f "$p" ] || continue
    pid="$(tr -dc '0-9' < "$p")"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then RUNNING="$RUNNING $(basename "$p" .pid)"; fi
  done
fi
if command -v lsof >/dev/null 2>&1; then
  for port in 8088 3000 8888 8001 8082; do
    lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 && RUNNING="$RUNNING port:$port"
  done
fi
if [ -n "$RUNNING" ]; then
  echo "  running:$RUNNING"
  ask "Stop all client apps now (runshore_apps.sh stop all)?" || { echo "Stopped here. The apps must be stopped before they can move. Nothing changed."; exit 0; }
  run bash "$OLD/runshore_apps.sh" stop all || true
else
  echo "  none running"
fi

# Scripts that also need a depth / repo-path fix (edited even if they do not name the old path).
SPECIFIC_OLD="check_app_deployments.sh sybase-java/lib.sh sybase-java/workload.sh sybase-java/setup-sybase-java.sh
django/setup/run-customer-order-workload-commit.sh django/setup/run-customer-order-workload.sh
django/setup/test-customer-order-workload-concurrency.sh runshore_apps.sh wordpress/setup/setup-wordpress.sh
sybase-java/runshore_show_sybasejava_grants.sh sybase-java/runshore_check_sybasejava_splunk.sh"
{ find_refs "$OLD"; for f in $SPECIFIC_OLD; do if [ -f "$OLD/$f" ]; then echo "$OLD/$f"; fi; done; } | sort -u > "$WORK/refs-old.txt"
for f in $SPECIFIC_OLD; do [ -f "$OLD/$f" ] || { echo "STOP: expected $OLD/$f (needs a path fix) but it is missing. Nothing changed."; exit 1; }; done
echo
echo "Files that refer to $OLD: $(wc -l < "$WORK/refs-old.txt")"
awk -F/ '{ if ($1=="tools" && $2=="client-apps") print "  (moving) " $3; else print "  " $1 "/" $2 }' "$WORK/refs-old.txt" | sort | uniq -c
STATE_REFS=""
[ -d "$STATE" ] && STATE_REFS="$(grep -rIl "$REPO/$OLD" "$STATE" 2>/dev/null || true)"
echo "Saved app state files with the old path: $(printf '%s' "$STATE_REFS" | grep -c . || true)"
echo
ask "Move $OLD -> $NEW and update every reference?" || { echo "Cancelled. Nothing changed."; exit 0; }

# ----------------------------------------------------------------------------
step "2. Backup"
run mkdir -p "$BACKUP"
cp "$WORK/refs-old.txt" "$BACKUP/refs-old.txt"
echo "+ tar of every file that will be edited (original contents)"
( cd "$REPO" && tar -cf "$BACKUP/edited-files.tar" -T "$WORK/refs-old.txt" )
if [ -d "$STATE" ]; then echo "+ tar of $STATE"; ( cd "$HOME" && tar -cf "$BACKUP/state.tar" .runshore-apps ); fi
cat > "$BACKUP/ROLLBACK.sh" <<EOF
#!/usr/bin/env bash
# RUN ON: Mac. Puts the client apps back in $OLD with their original contents.
set -Eeuo pipefail
cd "$REPO"
if [ -d "$NEW" ] && [ ! -e "$OLD" ]; then echo "+ mv $NEW $OLD"; mv "$NEW" "$OLD"; fi
if [ -f "tools/environments/$FIXSCRIPT" ] && [ -f "$BACKUP/FIXSCRIPT_MOVED" ]; then mv "tools/environments/$FIXSCRIPT" "$OLD/"; fi
tar -xf "$BACKUP/edited-files.tar" -C "$REPO"
[ -f "$BACKUP/state.tar" ] && tar -xf "$BACKUP/state.tar" -C "$HOME"
echo "Rolled back. Restart npm run dev; Django may need: bash $OLD/django/install-django.sh"
EOF
chmod +x "$BACKUP/ROLLBACK.sh"
echo "Backup: $BACKUP (ROLLBACK.sh inside)"

# ----------------------------------------------------------------------------
step "3. Move"
APPLIED=1
if [ -f "$OLD/$FIXSCRIPT" ]; then
  run mkdir -p tools/environments
  run mv "$OLD/$FIXSCRIPT" "tools/environments/$FIXSCRIPT"
  touch "$BACKUP/FIXSCRIPT_MOVED"
fi
run mv "$OLD" "$NEW"

# Paths after the move (inside the apps folder they now start with apps/).
sed -e "s#^$OLD/$FIXSCRIPT\$#tools/environments/$FIXSCRIPT#" -e "s#^$OLD/#$NEW/#" "$WORK/refs-old.txt" > "$WORK/edited-new.txt"

# ----------------------------------------------------------------------------
step "4. Update references"
cat > "$WORK/edit.py" <<'PY'
import sys, pathlib
repo = pathlib.Path(sys.argv[1]); files = pathlib.Path(sys.argv[2]).read_text().split()
OLD, NEW = "tools/client-apps", "apps"
# Exact, one-off fixes (path depth is one level less; old hard-coded repo paths).
SPECIFIC = {
  "apps/check_app_deployments.sh": [('REPO="$(cd "$APPS/../.." && pwd)"', 'REPO="$(cd "$APPS/.." && pwd)"')],
  "apps/sybase-java/lib.sh": [('REPO="$(cd "$APPS/../.." && pwd)"', 'REPO="$(cd "$APPS/.." && pwd)"')],
  "apps/sybase-java/workload.sh": [('REPO="$(cd "$APPS/../.." && pwd)"', 'REPO="$(cd "$APPS/.." && pwd)"')],
  "apps/sybase-java/setup-sybase-java.sh": [('"${SCRIPT_DIR}/../../.."', '"${SCRIPT_DIR}/../.."')],
  "apps/django/setup/run-customer-order-workload-commit.sh": [('"$SCRIPT_DIR/../../../.."', '"$SCRIPT_DIR/../../.."')],
  "apps/django/setup/run-customer-order-workload.sh": [('"$SCRIPT_DIR/../../../.."', '"$SCRIPT_DIR/../../.."')],
  "apps/django/setup/test-customer-order-workload-concurrency.sh": [('"$SCRIPT_DIR/../../../.."', '"$SCRIPT_DIR/../../.."')],
  "apps/runshore_apps.sh": [('REPO="${REPO:-$HOME/platforrm-db-ob-release_v1}"', 'REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"')],
  "apps/wordpress/setup/setup-wordpress.sh": [('REPO="$HOME/platforrm-db-ob-release_v1"', 'REPO="$(cd "$(dirname "$0")/../../.." && pwd)"')],
  "apps/sybase-java/runshore_show_sybasejava_grants.sh": [('REPO="${RUNSHORE_REPO:-$HOME/platforrm-db-ob-release_v1}"', 'REPO="${RUNSHORE_REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"')],
  "apps/sybase-java/runshore_check_sybasejava_splunk.sh": [('REPO="${RUNSHORE_REPO:-$HOME/platforrm-db-ob-release_v1}"', 'REPO="${RUNSHORE_REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"')],
}
bad = 0
for rel in files:
    p = repo / rel
    s = p.read_text(encoding="utf-8", errors="surrogateescape")
    for old, new in SPECIFIC.get(rel, []):
        n = s.count(old)
        if n != 1:
            print(f"  PROBLEM {rel}: expected 1 of {old!r}, found {n}"); bad += 1; continue
        s = s.replace(old, new)
        print(f"  fixed   {rel}: {old}  ->  {new}")
    n = s.count(OLD)
    s = s.replace(OLD, NEW)
    p.write_text(s, encoding="utf-8", errors="surrogateescape")
    print(f"  updated {rel} ({n} reference{'s' if n != 1 else ''})")
missing = [k for k in SPECIFIC if k not in files]
for k in missing:
    print(f"  PROBLEM {k}: expected in the reference list but not found"); bad += 1
sys.exit(1 if bad else 0)
PY
run python3 "$WORK/edit.py" "$REPO" "$WORK/edited-new.txt"

if [ -n "$STATE_REFS" ]; then
  echo "+ update the old path in the saved app state"
  printf '%s\n' "$STATE_REFS" | while IFS= read -r f; do
    [ -f "$f" ] || continue
    python3 - "$f" "$REPO/$OLD" "$REPO/$NEW" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text(errors="surrogateescape"); p.write_text(s.replace(sys.argv[2], sys.argv[3]), errors="surrogateescape")
print(f"  updated {p}")
PY
  done
fi

# ----------------------------------------------------------------------------
step "5. Validate"
validate
APPLIED=0
echo "Validation OK."

# ----------------------------------------------------------------------------
step "6. Django virtual environment"
echo "A Python venv keeps its old folder in its scripts, so it is rebuilt after a move."
if ask "Rebuild Django's venv now (apps/django/install-django.sh, needs the internet)?"; then
  run rm -rf "$NEW/django/application/venv"
  run bash "$NEW/django/install-django.sh"
else
  echo "Skipped. Before starting Django: bash $NEW/django/install-django.sh (after removing $NEW/django/application/venv)."
fi

step "7. Done"
echo "Moved: $OLD -> $NEW   (operator fix script -> tools/environments/$FIXSCRIPT)"
echo "Edited: $(wc -l < "$WORK/edited-new.txt") files. List: $BACKUP/refs-old.txt"
echo
echo "NEXT (you):"
echo "  1. Restart your 'npm run dev' (the backend runs as go run and keeps the old path until restarted)."
echo "  2. Start the apps from DEMO > Apps (Django: Start)."
echo
echo "Rollback: bash \"$BACKUP/ROLLBACK.sh\""
echo
echo "RESULT: client apps moved to $NEW, every reference updated, validation OK. Nothing committed."
