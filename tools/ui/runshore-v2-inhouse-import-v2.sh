#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-import-v2.sh   (Inhouse phase 3, v2: cluster, capacity, stop/start)
# RUN ON: Mac. One change, the same rules on every scope (local, AWS, Azure, GCP):
#   - imports belong to the Inhouse workspace (any other workspace is refused);
#   - ADMIN settings: Inhouse cluster (kube context), copies running at most (2), memory kept spare
#     (2 GiB), auto-stop (120 min); empty = default; read at each import, no restart needed;
#   - each import is pinned to its cluster: every kubectl call and Drop use that context;
#   - capacity guard before Restore, before provision and before Start;
#   - Stop / Start (data kept); unregistered copies stop by themselves after the auto-stop time;
#   - memory per engine (MySQL 1Gi, PostgreSQL 512Mi, MongoDB 1Gi + WiredTiger cache 0.25 GB, ASE 2Gi);
#   - SAP ASE copies are local only; a failed start says what really happened (pod state, events, logs);
#   - MySQL: passwords via MYSQL_PWD (a silent success no longer reads as a failure); ready only over TCP;
#   - Inhouse databases lists every RunShore-owned instance: copies (running / stopped / starting /
#     missing, read live), imports in progress or failed, and orphans (an instance with no import),
#     with Stop / Start / Drop in Actions; Drop asks once.
# Installing changes no database or service.
#   1. SHA check + backup (14 changed); 2. copy payload (14 changed + 2 new);
#   3. bash -n, gofmt (changed Go files only), go vet, go test (all routes), npm run build;
#      any failure restores everything; 4. rebuild + restart (asks).
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/inhouse-import-v2"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/inhouse-import-v2-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/inhouse-import-v2-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/inhouse_imports.go ui/backend/routes/inhouse_imports_test.go ui/backend/routes/admin_credentials.go ui/backend/routes/admin_credential_extras.go
  inhouse/import/lib/imp.sh inhouse/import/mysql/import.sh inhouse/import/postgresql/import.sh inhouse/import/mongodb/import.sh inhouse/import/sybase/import.sh
  ui/frontend/src/components/inhouse/InhouseImportPanel.jsx
  ui/backend/routes/observe_customer_databases.go ui/backend/routes/observe_customer_databases_store.go
  ui/frontend/src/components/observe/observeApi.js ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx)
NEW=(ui/backend/routes/inhouse_cluster.go ui/backend/routes/inhouse_cluster_test.go)
expect() { case "$1" in
  ui/backend/routes/inhouse_imports.go) echo a274671f55c8b60a5dd2edc0a7af94b192a8890585219bb259d931d39f4a89b3;;
  ui/backend/routes/inhouse_imports_test.go) echo 0cb099dd37c3f116d1d7bec4c7deadf6daf9325aabb09e6b52c4b5ce5cdb90d9;;
  ui/backend/routes/admin_credentials.go) echo 80a6245a600552bc405d6f96472d86e6d84a8c56c2b50f0f1d217b1a409ba957;;
  ui/backend/routes/admin_credential_extras.go) echo 92edc7c82d19b5ced778607d3f95971f10b8499fdcb8bef0ac3faa8eb7d7bd4f;;
  inhouse/import/lib/imp.sh) echo 223481442238e66ca2f83af00272f2c6f3b336523a870567dd6d66246ba2cf15;;
  inhouse/import/mysql/import.sh) echo f2d814dd1d1ccf11369f56c6a46ef15d8524bc955e7a2b555de47ef49bf8f1aa;;
  inhouse/import/postgresql/import.sh) echo bf7cb8263db13991cd06b92a77163f2321152b19aaad5c387f1e1fe85e34f938;;
  inhouse/import/mongodb/import.sh) echo e283465dbc88669c5d59799f1eeeab5208818a7958644b4fd08ddcb2f321e35a;;
  inhouse/import/sybase/import.sh) echo 7f0cc6d41dbc54742f6b8eb017489b932c9fdc637663a9275575dfd3836ede12;;
  ui/frontend/src/components/inhouse/InhouseImportPanel.jsx) echo 5ddbbca096fa8281ebb867a26c77f68b3c1c7c75af3f1afb4257ce52568e4368;;
  ui/backend/routes/observe_customer_databases.go) echo edd702a0bbfc71911db4be2f46246e920c54117e5974b40aa29c0d6a8ef5e302;;
  ui/backend/routes/observe_customer_databases_store.go) echo 5367df5fe2dbe84d9591ed649e2f25c08c81efa2a85184b11d6134f11ddf1b95;;
  ui/frontend/src/components/observe/observeApi.js) echo bf96d741867020d0ea6cbed817f95d7ab7d956614292a8c1ae4e5ebc0b69e8c8;;
  ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx) echo 07862262610224e220e4320623b6ee3cb958a77d9ce44a38ef9b61a3a33dcfb3;;
  *) echo none;; esac; }
run() { echo "+ $*"; "$@"; }
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
sha() { shasum -a 256 "$1" | cut -c1-64; }
APPLIED=0; OK=0
restore() { echo; echo "=== FAILED: restoring ==="; for f in "${CHANGED[@]}"; do cat "$BACKUP/$f" > "$REPO/$f" && echo "  restored $f"; done; for f in "${NEW[@]}"; do rm -f "$REPO/$f" && echo "  removed $f"; done; }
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
for f in "${NEW[@]}"; do echo "+ cp payload/$f $f"; cp "$PAY/$f" "$REPO/$f"; done

echo; echo "=== 3. Checks ==="
for f in "${CHANGED[@]}"; do case "$f" in *.sh) run bash -n "$REPO/$f";; esac; done
cd "$REPO/ui/backend"
GO_FILES=(); for f in "${CHANGED[@]}" "${NEW[@]}"; do case "$f" in ui/backend/*.go) GO_FILES+=("${f#ui/backend/}");; esac; done
echo "+ gofmt -l ${GO_FILES[*]}"; BAD="$(gofmt -l "${GO_FILES[@]}")"; [ -z "$BAD" ] || { echo "  not formatted: $BAD"; exit 1; }
run go vet ./routes/
run go test -count=1 ./routes/
cd "$REPO/ui/frontend"; echo "+ npm run build"; npm run build > /tmp/rs-inhouse-v2-build.log 2>&1 || { tail -20 /tmp/rs-inhouse-v2-build.log; exit 1; }; tail -2 /tmp/rs-inhouse-v2-build.log
OK=1; echo; echo "RESULT: installed and checked."

echo; echo "=== 4. Rebuild and restart RunShore ==="
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then echo "  Lima VM runshore-linux is running: run limactl stop runshore-linux, then bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full)?"; then cd "$REPO"; run bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else echo "  Not rebuilt. Later: bash scripts/runtime/manage-stack.sh full"; fi
echo
echo "Then: ADMIN shows the four Inhouse settings (empty = defaults). INHOUSE > Databases lists every Inhouse instance"
echo "(copies, failed imports, orphans) with Stop / Start / Drop; Import shows each copy's cluster. Test it: bash tools/inhouse/runshore-v2-inhouse-import-smoke.sh"
