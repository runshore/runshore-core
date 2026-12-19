#!/usr/bin/env bash
###############################################################################
# tools/environments/runshore-demo-sybasejava-recover.sh
# WHERE TO RUN: the Mac (Terminal), in ~/runshore-v2. Uses kubectl (minikube).
#
# DEMO Customer Orders (Spring Boot) will not start because the login
# runshore_app exists in DEMO's ASE but its Secret runshore-app-credentials is
# gone, and V1 never resets an existing password (apps/sybase-java/lib.sh).
# V1's own way back is used, unchanged:
#   1. show the state      Secrets and logins (names only, no passwords)
#   2. teardown.sh         stop the app, drop logins runshore_app/runshore_workload
#                          and their Secrets, EXPORT the demo rows, drop the 3 demo
#                          tables (runtime/assessments/sybasejava/ keeps the export)
#   3. deploy.sh           new logins + Secrets (generated passwords, never shown),
#                          tables + seed, grants, build, start, smoke test
# Never touched: assessmentdb, platform-sybase, the CUSTOMER laptop, secure.sh, git.
# Asks once before step 2. Output is saved to logs/ and copied to the clipboard.
###############################################################################
set -uo pipefail
REPO="$HOME/runshore-v2"
SJ="$REPO/apps/sybase-java"
NS="sybase"
LOG_DIR="$REPO/logs/environments"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/demo-sybasejava-recover-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1

finish() {
  local rc=$?
  echo
  echo "Log: ${LOG#$REPO/}"
  command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to the clipboard)"
  exit "$rc"
}
trap finish EXIT

run() { echo "+ $*"; "$@"; }

echo "== DEMO Customer Orders: recover the app login == $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "   Where: Mac. Repo: $REPO"
[[ -d "$SJ" ]] || { echo "[FAIL] $SJ not found -- run this on the Mac"; exit 1; }
cd "$REPO" || exit 1

echo
echo "== 1/3 State (names only) =="
run kubectl --context minikube get --raw=/readyz >/dev/null || { echo "[FAIL] minikube is not answering; start it first"; exit 1; }
echo "[OK] minikube answers"
for s in platform-sybase-credentials runshore-app-credentials runshore-workload-credentials; do
  if kubectl -n "$NS" get secret "$s" >/dev/null 2>&1; then echo "  Secret $s: present"; else echo "  Secret $s: MISSING"; fi
done
echo "+ kubectl -n $NS get secret runshore-app-credentials   (presence only)"
if kubectl -n "$NS" get secret runshore-app-credentials >/dev/null 2>&1; then
  echo "[INFO] Secret runshore-app-credentials is present now -- try Start in the Apps panel first;"
  echo "       if it still fails, rerun this script and answer y."
fi

echo
echo "== 2/3 Teardown (V1 apps/sybase-java/teardown.sh, unchanged) =="
echo "   Drops logins runshore_app + runshore_workload and their Secrets, exports the demo"
echo "   rows to apps/sybase-java/runtime/assessments/sybasejava/, then drops the tables"
echo "   customer_orders, products, customers. deploy.sh recreates and re-seeds them."
echo
read -r -p "Recreate DEMO's Customer Orders logins and tables? (Type y and Enter. Do not paste other commands while this waits.) " ans
[[ "$ans" == "y" ]] || { echo "[STOP] nothing changed"; exit 0; }
run bash "$SJ/teardown.sh" || { echo "[FAIL] teardown stopped (see above); nothing further was run"; exit 1; }

echo
echo "== 3/3 Deploy (V1 apps/sybase-java/deploy.sh, unchanged) =="
run bash "$SJ/deploy.sh" || { echo "[FAIL] deploy stopped (see above). The exported rows are in apps/sybase-java/runtime/assessments/sybasejava/"; exit 1; }

echo
echo "== Result =="
for s in runshore-app-credentials runshore-workload-credentials; do
  if kubectl -n "$NS" get secret "$s" >/dev/null 2>&1; then echo "  Secret $s: present"; else echo "  Secret $s: MISSING"; fi
done
echo "+ curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8082/api/health"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:8082/api/health || true)
if [[ "$code" == "200" ]]; then
  echo "[OK] Customer Orders answers on http://127.0.0.1:8082 (Apps panel shows App running)"
else
  echo "[INFO] app not answering on :8082 (HTTP ${code:-none}); press Start in the Apps panel -> Customer Orders"
fi
echo "[DONE]"
