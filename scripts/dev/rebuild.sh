#!/usr/bin/env bash
# scripts/dev/rebuild.sh - one place to rebuild RunShore after a code change.
#
#   scripts/dev/rebuild.sh backend    check + test + build the Go backend, replace the binary
#   scripts/dev/rebuild.sh frontend   build the React UI into ui/frontend/dist
#   scripts/dev/rebuild.sh all        both
#
# Backend: gofmt (check only), go vet, go test - all packages, once - then go build.
# The binary is replaced only after you confirm; the old one is backed up first.
# Nothing is stopped or started: restart the backend / gateway yourself afterwards.
# The Vite dev server (5173) reloads source by itself and needs no rebuild.
set -Eeuo pipefail
TARGET="${1:-}"
case "$TARGET" in backend|frontend|all) ;; *) sed -n '2,12p' "$0"; exit 2 ;; esac
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$HOME/Downloads/runshore_backups/rebuild_${TARGET}_$TS"
REPORT="$(mktemp)"; WORK="$(mktemp -d)"
exec > >(tee "$REPORT") 2>&1
trap 'rm -rf "$WORK"; echo; echo "Report: $REPORT"; command -v pbcopy >/dev/null && pbcopy < "$REPORT" && echo "(copied to clipboard)"' EXIT
say() { printf '\n== %s\n' "$*"; }
run() { echo "+ $*"; "$@"; }
ask() { read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = y ]; }
cd "$REPO"
echo "Repo: $REPO"

rebuild_backend() {
  local bin="ui/backend/database-assessment-platform"
  say "Backend 1/4: format check"
  echo "+ gofmt -l ui/backend"
  local bad; bad="$(gofmt -l ui/backend | grep -v '/vendor/' || true)"
  if [ -n "$bad" ]; then
    echo "[FAIL] not gofmt-formatted (nothing changed):"; echo "$bad"
    echo "Fix with: gofmt -w $(echo $bad)"; return 1
  fi
  echo "[OK] formatted"
  say "Backend 2/4: go vet + go test (all packages)"
  (cd ui/backend && run go vet ./... && run go test ./... -count=1) || { echo "[FAIL] vet/tests - nothing changed"; return 1; }
  say "Backend 3/4: build"
  (cd ui/backend && run go build -o "$WORK/new-binary" .) || { echo "[FAIL] build - nothing changed"; return 1; }
  echo "[OK] built $(wc -c < "$WORK/new-binary" | tr -d ' ') bytes"
  say "Backend 4/4: replace the binary"
  ask "Replace $bin now (old one backed up)?" || { echo "[STOP] binary not replaced"; return 0; }
  mkdir -p "$BACKUP"
  [ -f "$bin" ] && run cp -p "$bin" "$BACKUP/"
  run cp "$WORK/new-binary" "$bin.new" && run chmod 755 "$bin.new" && run mv -f "$bin.new" "$bin"
  echo "[OK] new binary in place - restart the backend (port 8080) to use it"
  echo "Undo: cp -p $BACKUP/$(basename "$bin") $bin"
}

rebuild_frontend() {
  say "Frontend 1/2: check"
  grep -q '"build"' ui/frontend/package.json || { echo "[FAIL] ui/frontend/package.json has no build script"; return 1; }
  [ -d ui/frontend/node_modules ] || { echo "[FAIL] ui/frontend/node_modules missing - run: (cd ui/frontend && npm install)"; return 1; }
  say "Frontend 2/2: build into ui/frontend/dist"
  ask "Rebuild ui/frontend/dist now (old dist backed up)?" || { echo "[STOP] frontend not rebuilt"; return 0; }
  mkdir -p "$BACKUP"
  [ -d ui/frontend/dist ] && run tar -czf "$BACKUP/dist.tgz" -C ui/frontend dist
  if (cd ui/frontend && run npm run build); then
    echo "[OK] dist rebuilt - restart the gateway (port 9999) if it serves dist"
  else
    echo "[FAIL] build failed - restoring the old dist"
    [ -f "$BACKUP/dist.tgz" ] && rm -rf ui/frontend/dist && run tar -xzf "$BACKUP/dist.tgz" -C ui/frontend
    return 1
  fi
}

rc=0
case "$TARGET" in
  backend)  rebuild_backend || rc=1 ;;
  frontend) rebuild_frontend || rc=1 ;;
  all)      rebuild_backend || rc=1; [ $rc -eq 0 ] && { rebuild_frontend || rc=1; } ;;
esac
[ $rc -eq 0 ] && echo "[DONE]" || echo "[FAILED] see above"
exit $rc
