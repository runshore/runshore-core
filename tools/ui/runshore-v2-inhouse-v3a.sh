#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-v3a.sh   (Inhouse v3a: database servers)
# RUN ON: Mac. INHOUSE > Databases gets "Database servers" (right column, above Add database): a customer's
# server is created first (customer, engine, version, expected data size). Its Plan sizes the volume
# (data + headroom + the engine's own files) and checks the Inhouse cluster's disk, memory and copies:
# when it does not fit, it stops and advises (a cloud scope, or the customer's engineers add storage);
# RunShore never adds storage itself. One server per customer, engine and version; Stop / Start / Drop;
# auto-stop covers servers and skips while the cluster is down. New ADMIN setting: Inhouse storage
# headroom (%), empty = 30. Same rules on every scope; SAP ASE servers are local only.
# Right-hand column on every CUSTOMER and INHOUSE page now runs from Deploy to Destroy (Import included).
# Imports are unchanged here (v3b imports into these servers). Installing changes no database or service.
#   1. SHA check + backup (7 changed); 2. copy payload (7 changed + 9 new);
#   3. bash -n, gofmt (changed Go files only), go vet, go test (all routes), npm run build;
#      any failure restores everything; 4. rebuild + restart (asks).
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/inhouse-v3a"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/inhouse-v3a-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/inhouse-v3a-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/inhouse_cluster.go ui/backend/routes/inhouse_cluster_test.go ui/backend/routes/inhouse_imports.go ui/backend/routes/admin_credentials.go ui/backend/routes/admin_credential_extras.go ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx ui/frontend/src/components/shared/layout.js)
NEW=(ui/backend/routes/inhouse_servers.go ui/backend/routes/inhouse_servers_test.go ui/backend/routes/inhouse_plan.go inhouse/server/lib/srv.sh inhouse/server/mysql/server.sh inhouse/server/postgresql/server.sh inhouse/server/mongodb/server.sh inhouse/server/sybase/server.sh ui/frontend/src/components/inhouse/InhouseServersPanel.jsx)
expect() { case "$1" in
  ui/backend/routes/inhouse_cluster.go) echo b90242b2f2b614827b9625cd51838298ddbf820d9e70f45c129fbebed0a673aa;;
  ui/backend/routes/inhouse_cluster_test.go) echo 289e106d6d231ca7257bbfb7b62d1a22c1abd4af76e7983afafd9ed390576c65;;
  ui/backend/routes/inhouse_imports.go) echo 5f838199ae78fbf999820e835c2fffefaca78c1433eafd3f719d6109620eaf34;;
  ui/backend/routes/admin_credentials.go) echo a605cd0fb8296d316ee20b3366ffe8896f1cd47b065324996eb6167161258d0e;;
  ui/backend/routes/admin_credential_extras.go) echo bff9ad33d5258ef8df5c9305c503bc7807b97fb9d428a3cb8ed0ad83a8cc4351;;
  ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx) echo 49061103312ee1e036ebc19ba42bd30b5307ea2f2214b1831291f29914d5733e;;
  ui/frontend/src/components/shared/layout.js) echo 0e33ab4ed81d3e9af25feb422379afae931a2ec8a44b88303f55cce52e72fb0a;;
  *) echo none;; esac; }
run() { echo "+ $*"; "$@"; }
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
sha() { shasum -a 256 "$1" | cut -c1-64; }
APPLIED=0; OK=0
restore() { echo; echo "=== FAILED: restoring ==="; for f in "${CHANGED[@]}"; do cat "$BACKUP/$f" > "$REPO/$f" && echo "  restored $f"; done; for f in "${NEW[@]}"; do rm -f "$REPO/$f" && echo "  removed $f"; done; rmdir "$REPO"/inhouse/server/* "$REPO"/inhouse/server 2>/dev/null || true; }
finish() { local rc=$?; if [ "$APPLIED" = 1 ] && [ "$OK" != 1 ] && [ "$rc" != 0 ]; then restore; fi; echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard.)"; }; }
trap finish EXIT

echo "=== 1. Check and back up ==="
for f in "${CHANGED[@]}" "${NEW[@]}"; do [ -f "$PAY/$f" ] || { echo "  payload missing: $f. Nothing changed."; exit 1; }; done
for f in "${CHANGED[@]}"; do s="$(sha "$REPO/$f")"
  if [ "$s" = "$(sha "$PAY/$f")" ]; then echo "  $f: already the new version"
  elif [ "$s" = "$(expect "$f")" ]; then echo "  $f: expected version"
  else echo "  $f: changed since this installer was made. Nothing changed."; exit 1; fi; done
for f in "${NEW[@]}"; do if [ -f "$REPO/$f" ] && ! cmp -s "$PAY/$f" "$REPO/$f"; then echo "  $f already exists and differs. Nothing changed."; exit 1; fi; done
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; done; echo "  backup: ${BACKUP#$REPO/}"

echo; echo "=== 2. Install ==="; APPLIED=1
for f in "${CHANGED[@]}"; do echo "+ payload/$f -> $f (file mode kept)"; cat "$PAY/$f" > "$REPO/$f"; done
for f in "${NEW[@]}"; do echo "+ cp payload/$f $f"; mkdir -p "$REPO/$(dirname "$f")"; cp "$PAY/$f" "$REPO/$f"; done

echo; echo "=== 3. Checks ==="
for f in "${CHANGED[@]}" "${NEW[@]}"; do case "$f" in *.sh) run bash -n "$REPO/$f";; esac; done
cd "$REPO/ui/backend"
GO_FILES=(); for f in "${CHANGED[@]}" "${NEW[@]}"; do case "$f" in ui/backend/*.go) GO_FILES+=("${f#ui/backend/}");; esac; done
echo "+ gofmt -l ${GO_FILES[*]}"; BAD="$(gofmt -l "${GO_FILES[@]}")"; [ -z "$BAD" ] || { echo "  not formatted: $BAD"; exit 1; }
run go vet ./routes/
run go test -count=1 ./routes/
cd "$REPO/ui/frontend"; echo "+ npm run build"; npm run build > /tmp/rs-inhouse-v3a-build.log 2>&1 || { tail -20 /tmp/rs-inhouse-v3a-build.log; exit 1; }; tail -2 /tmp/rs-inhouse-v3a-build.log
OK=1; echo; echo "RESULT: installed and checked."

echo; echo "=== 4. Rebuild and restart RunShore ==="
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then echo "  Lima VM runshore-linux is running: run limactl stop runshore-linux, then bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full)?"; then cd "$REPO"; run bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else echo "  Not rebuilt. Later: bash scripts/runtime/manage-stack.sh full"; fi
echo
echo "Then: reload the page (Cmd+R). INHOUSE > Databases: Database servers (right column). Plan a server for customer"
echo "smoke (for example MySQL 8.0, 700 MB), Create, watch it run, Stop, Start, Drop. ADMIN shows Inhouse storage headroom (%)."
