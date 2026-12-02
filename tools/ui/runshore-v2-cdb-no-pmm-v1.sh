#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-no-pmm-v1.sh
# RUN ON: Mac. Test connection, Discover and Activity for customer databases stopped with
# "PMM is not running here" although they do not need PMM: their SQL runs from this host's client;
# PMM's pod was used only for one in-cluster TCP check.
# Now, in the PMM adapters for MySQL, PostgreSQL and MongoDB (consistency rule; ASE has no PMM adapter):
#   test | discover | activity  -> run without PMM (WARN line; the in-cluster TCP check is skipped,
#                                  the check from this host still runs)
#   register | unregister | monitor -> still need PMM (unchanged)
# 1. Back up 3 files. 2. Edit (anchors checked). 3. bash -n. Failure: files restored.
# Scripts are read at each run: no restart needed.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/cdb-no-pmm-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/cdb-no-pmm-v1-$TS"
exec > >(tee "$LOG") 2>&1
P=observability/pmm/registration/remote
CHANGED=($P/mysql/customer_db.sh $P/postgresql/customer_db.sh $P/mongodb/customer_db.sh)
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then
    echo; echo "=== FAILED: restoring the files ==="
    for f in "${CHANGED[@]}"; do cp -p "$BACKUP/$f" "$REPO/$f" && echo "  restored $f"; done
  fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. Back up ==="
if grep -q 'runshore-cdb-no-pmm' "$REPO/${CHANGED[0]}"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: PMM optional for test/discover/activity in the mysql, postgresql and mongodb adapters"
python3 - "$REPO" "${CHANGED[@]}" <<'PY'
import sys, re, pathlib
root = pathlib.Path(sys.argv[1])
for rel in sys.argv[2:]:
    p = root / rel; s = p.read_text()
    m = re.search(r'if \[ -z "\$POD" \]; then\s*(fail "PMM is not running here\.[^"\n]*")\s*;?\s*finish\s*;?\s*fi', s)
    if not m: sys.exit(f"  PMM check not found in {rel}")
    s = s[:m.start()] + ('if [ -z "$POD" ]; then  # runshore-cdb-no-pmm: test/discover/activity do not need PMM\n'
        '  case "$ACTION" in\n'
        '    test|discover|activity) NO_PMM=1; warn "PMM is not running: PMM-only checks skipped ($ACTION does not need PMM)";;\n'
        f'    *) {m.group(1)}; finish;;\n'
        '  esac\nfi') + s[m.end():]
    old = 'pass "PMM server pod $POD is running (namespace $NS)"'
    if s.count(old) != 1: sys.exit(f"  pass line not found once in {rel}")
    s = s.replace(old, '[ -n "${NO_PMM:-}" ] || ' + old)
    old = 'if kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- bash -c "timeout 5 bash -c \'</dev/tcp/$HOST/$CDB_PORT\'" >/dev/null 2>&1; then'
    if s.count(old) != 1: sys.exit(f"  in-cluster TCP check not found once in {rel}")
    s = s.replace(old, 'if [ -n "${NO_PMM:-}" ]; then warn "Network: in-cluster check skipped (PMM is not running)"\nel' + old[0:])
    p.write_text(s); print(f"  edited {rel}")
PY
for f in "${CHANGED[@]}"; do echo "+ bash -n $f"; bash -n "$REPO/$f"; done
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: Discover -> Run discovery (and Test connection) with PMM stopped."
