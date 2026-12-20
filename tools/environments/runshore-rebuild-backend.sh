#!/usr/bin/env bash
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
# runshore-rebuild-backend.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-rebuild-backend.sh
#       (tools/repo-sync.sh runs the same steps automatically when a sync brings a Go change)
# DOCS: docs/repo-sync/README.md section 3
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Linux Lima VM (limactl) and the
# Windows laptop's WSL (ssh runshore-laptop -> wsl.exe) by itself. The Mac is not changed.
#
# WHY: the 23 Nov sync brought a Go backend change (ADMIN AWS key rotation fix) to Linux
# and Windows. Their running backend binary is the old one until it is rebuilt.
#
# PER ENVIRONMENT (Linux, then Windows):
#   1. go vet ./routes/ ; go test -count=1 ./routes/   (any failure -> nothing changed)
#   2. backup ui/backend/database-assessment-platform -> .bak-<time>
#      go build -o database-assessment-platform.new . -> swapped in only if the build works
#   3. systemctl restart runshore-stack.service (as root), then checks:
#      service active, :5173 and :8080 listening, UI HTTP 200 inside the machine
# Idempotent: re-running rebuilds the same source and restarts again (harmless).
# Options (environment variables on the Mac):
#   RUNSHORE_ONLY=linux|windows   do one environment only
#   RUNSHORE_TEST_SKIP=<TestName>  skip ONE named test (logged loudly; vet and every other
#                                  test still run). Known case 23 Nov: TestEnsurePMMWebAccessStartsTunnel
#                                  stalls on Windows WSL only (open item, not related to the ADMIN fix).
set -u
TS=$(date +%Y%m%d-%H%M%S)
REPO_MAC="$HOME/platform-db-macos-rel_v1"; mkdir -p "$REPO_MAC/logs/environments"
LOG="$REPO_MAC/logs/environments/rebuild-backend-$TS.log"
LIMA_VM="runshore-linux"; LINUX_REPO="${RS_LINUX_REPO:?set in local/machines.env}"
WIN_HOST="runshore-laptop"; DISTRO="RunShore-Ubuntu-24.04"; WIN_USER="${RS_WIN_USER:?set in local/machines.env}"; WIN_REPO="${RS_WIN_REPO:?set in local/machines.env}"
exec > >(tee "$LOG") 2>&1
step()  { printf '\n==== %s ====\n' "$*"; }
clean() { tr -d '\000\r' | grep -av -E '^(\*\* (WARNING|This session|The server)|wsl: Failed to start the systemd user session)'; }
res()   { printf '%s\n' "$1" | sed -n 's/^RESULT=//p' | tail -1; }

BUILD=$(cat <<'EOF'
set -u
R="$1"; TS="$2"; SKIP="${3:-}"; cd "$R/ui/backend" 2>/dev/null || { echo "RESULT=FAIL repo not found: $R"; exit 0; }
run() { echo "  + $*"; "$@" 2>&1 | tail -8 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
echo "  machine: $(hostname)   repo: $R   commit: $(git -C "$R" log --oneline -1 | cut -c1-60)"
command -v go >/dev/null || { echo "RESULT=FAIL go not found on PATH"; exit 0; }
run go version
run go vet ./routes/ || { echo "RESULT=FAIL go vet - nothing changed"; exit 0; }
if [ -n "$SKIP" ]; then echo "  !! SKIPPING ONE TEST by request: $SKIP"; run go test -count=1 -skip "$SKIP" ./routes/ || { echo "RESULT=FAIL go test - nothing changed"; exit 0; }
else run go test -count=1 ./routes/ || { echo "RESULT=FAIL go test - nothing changed"; exit 0; }; fi
echo "  + go test -count=1 -run 'Rotation|SingleField|BadPair|FirstTime|PendingNever' ./routes/"
go test -count=1 -run 'Rotation|SingleField|BadPair|FirstTime|PendingNever' -v ./routes/ 2>&1 | grep -E '^(--- |ok|FAIL)' | sed 's/^/      /'
if [ -f database-assessment-platform ]; then run cp -p database-assessment-platform "database-assessment-platform.bak-$TS"; fi
run go build -o database-assessment-platform.new . || { rm -f database-assessment-platform.new; echo "RESULT=FAIL go build - old binary kept, nothing changed"; exit 0; }
run mv -f database-assessment-platform.new database-assessment-platform
chmod +x database-assessment-platform
echo "RESULT=BUILT"
EOF
)
CHECK=$(cat <<'EOF'
echo "  + systemctl restart runshore-stack.service"
systemctl restart runshore-stack.service 2>&1 | sed 's/^/      /'
# Vite can take ~50 s to come up on WSL after a restart: poll up to 120 s
C=000; for i in $(seq 1 24); do sleep 5; C=$(curl -s -o /dev/null --max-time 5 -w '%{http_code}' http://127.0.0.1:5173/); [ "$C" = 200 ] && break; done
echo "  service: $(systemctl is-active runshore-stack.service)"
ss -ltn 2>/dev/null | awk '/:(5173|8080) /{print "  listening " $4}'
echo "  UI http://127.0.0.1:5173/ -> HTTP $C (after $((i*5)) s)"
[ "$(systemctl is-active runshore-stack.service)" = active ] && [ "$C" = 200 ] && echo "RESULT=OK" || echo "RESULT=FAIL after restart"
EOF
)
B64B=$(printf '%s' "$BUILD" | base64 | tr -d '\n'); B64C=$(printf '%s' "$CHECK" | base64 | tr -d '\n')
SUMMARY=()
SKIPT="$(printf '%s' "${RUNSHORE_TEST_SKIP:-}" | tr -cd 'A-Za-z0-9_|')"; ONLY="${RUNSHORE_ONLY:-}"
[ -n "$SKIPT" ] && echo "!! Test skipped by request in this run: $SKIPT"

step "1/2 Linux  Lima $LIMA_VM"
if [ "$ONLY" = windows ]; then echo "  skipped (RUNSHORE_ONLY=windows)"; SUMMARY+=("Linux   : skipped by request")
elif [ "$(limactl list --format '{{.Status}}' "$LIMA_VM" 2>/dev/null | tail -1)" != Running ]; then
  echo "  Lima VM not running -> skipped (limactl start $LIMA_VM)"; SUMMARY+=("Linux   : SKIPPED (VM not running)")
else
  echo "+ limactl shell --workdir / $LIMA_VM bash -l -s -- $LINUX_REPO $TS $SKIPT   (build as the VM user)"
  OUT=$(printf '%s' "$BUILD" | limactl shell --workdir / "$LIMA_VM" bash -l -s -- "$LINUX_REPO" "$TS" "$SKIPT" 2>&1); echo "$OUT"
  if [ "$(res "$OUT")" = BUILT ]; then
    echo "+ limactl shell --workdir / $LIMA_VM sudo bash -s   (restart + checks as root)"
    OUT=$(printf '%s' "$CHECK" | limactl shell --workdir / "$LIMA_VM" sudo bash -s 2>&1); echo "$OUT"
  fi
  SUMMARY+=("Linux   : $(res "$OUT")")
fi

step "2/2 Windows  WSL $DISTRO"
if [ "$ONLY" = linux ]; then echo "  skipped (RUNSHORE_ONLY=linux)"; SUMMARY+=("Windows : skipped by request")
elif ! ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" "echo ok" >/dev/null 2>&1; then
  echo "  laptop not reachable -> skipped"; SUMMARY+=("Windows : SKIPPED (laptop not reachable)")
else
  echo "+ ssh $WIN_HOST wsl.exe -d $DISTRO --user $WIN_USER --exec /bin/bash -lc '<build script> $WIN_REPO $TS $SKIPT'"
  OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" "wsl.exe -d $DISTRO --user $WIN_USER --exec /bin/bash -lc \"echo $B64B | base64 -d | bash -s -- $WIN_REPO $TS $SKIPT\"" 2>&1 | clean); echo "$OUT"
  if [ "$(res "$OUT")" = BUILT ]; then
    echo "+ ssh $WIN_HOST wsl.exe -d $DISTRO --user root --exec /bin/bash -c '<restart + checks>'"
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" "wsl.exe -d $DISTRO --user root --exec /bin/bash -c \"echo $B64C | base64 -d | bash\"" 2>&1 | clean); echo "$OUT"
    printf '  Windows side: curl.exe http://127.0.0.1:5173/ -> HTTP %s\n' "$(ssh -o BatchMode=yes "$WIN_HOST" 'curl.exe -s -o NUL --connect-timeout 5 -w "%{http_code}" http://127.0.0.1:5173/' 2>/dev/null | tr -d '\000\r' | tail -c 3)"
  fi
  SUMMARY+=("Windows : $(res "$OUT")")
fi

step "SUMMARY"
printf '%s\n' "${SUMMARY[@]}"
echo "Backups: ui/backend/database-assessment-platform.bak-$TS in each repo."
echo "Log: $LOG"
pbcopy < "$LOG" && echo "Full log copied to the clipboard."
