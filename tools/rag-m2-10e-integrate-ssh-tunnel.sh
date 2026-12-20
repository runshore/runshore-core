#!/usr/bin/env bash
# RunShore RAG — M2.5: use explicit SSH forwarding from Mac to Lima.
# WHERE TO RUN: Mac Terminal. Repo: ~/runshore-v2-containerd.
# Changes one file: tools/rag-m2-06-tei-measure.sh. No Kubernetes or Lima config changes.
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
TARGET="$REPO/tools/rag-m2-06-tei-measure.sh"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
LOGDIR="$REPO/logs/rag"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$LOGDIR/rag-m2-10e-integrate-ssh-tunnel-$STAMP.log"
BACKUP="$LOGDIR/backups/$STAMP/rag-m2-06-tei-measure.sh.before"
STEP_REL="tools/rag-m2-10e-integrate-ssh-tunnel.sh"
TARGET_REL="tools/rag-m2-06-tei-measure.sh"

say() { printf '\n========== %s ==========\n' "$*"; }
run() { printf '$'; printf ' %q' "$@"; printf '\n'; "$@"; }
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[ -d "$REPO/.git" ] || fail "Repository not found: $REPO"
mkdir -p "$LOGDIR"
exec > >(tee -a "$LOG") 2>&1

echo "RunShore RAG — M2.5: integrate the proven Lima SSH tunnel"
echo "Run on: Mac. Repository: $REPO"
echo "Change: route the Mac's TEI index-build connection through explicit SSH local forwarding."
echo "No Kubernetes API calls, deployments, scale changes or Lima configuration changes are made."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
read -r answer
[ "$answer" = y ] || fail "Cancelled. No repository files changed."

say "PRE-FLIGHT — REPOSITORY AND BASELINE"
if grep -Fq 'LIMA_SSH_TUNNEL_PID=$!' "$TARGET" \
   && grep -Fq 'ControlMaster=no' "$TARGET" \
   && grep -Fq 'ControlPath=none' "$TARGET" \
   && grep -Fq 'stop_lima_ssh_tunnel' "$TARGET" \
   && ! grep -Fq 'Waiting for Lima to forward guest port' "$TARGET"; then
  echo "[OK] Explicit SSH tunnel integration is already present. No changes made."
  echo "Current commit: $(git -C "$REPO" rev-parse --short HEAD)"
  echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then pbcopy < "$LOG"; fi
  exit 0
fi
BRANCH="$(git -C "$REPO" branch --show-current)"
printf '$ git branch --show-current\n%s\n' "$BRANCH"
[ "$BRANCH" = "work/containerd-runtime" ] || fail "Expected work/containerd-runtime; found $BRANCH"
HEAD="$(git -C "$REPO" rev-parse --short HEAD)"
printf '$ git log -1 --format=%%h\ %%s\n%s\n' "$(git -C "$REPO" log -1 --format='%h %s')"
[ -f "$TARGET" ] || fail "Missing target: $TARGET"
# Do not overwrite any uncommitted work on the target file.
git -C "$REPO" diff --quiet -- "$TARGET_REL" || fail "Target has unstaged edits; preserve and inspect them first."
git -C "$REPO" diff --cached --quiet -- "$TARGET_REL" || fail "Target has staged edits; preserve and inspect them first."
BASE_BLOB="$(git -C "$REPO" rev-parse "HEAD:$TARGET_REL")"
WORK_BLOB="$(git -C "$REPO" hash-object "$TARGET")"
[ "$BASE_BLOB" = "$WORK_BLOB" ] || fail "Target does not match the committed baseline."
shasum -a 256 "$TARGET"

say "VERIFY PREVIOUS TUNNEL TEST EVIDENCE"
# The generated config's multiplexing was shown to be the blocker: direct SSH and
# forwarding both passed when ControlMaster=no and ControlPath=none were supplied.
grep -q 'host_send lima pf-start "\$PORT"' "$TARGET" || fail "Expected Lima pf-start anchor not found."
grep -q 'host_send lima pf-stop' "$TARGET" || fail "Expected Lima pf-stop anchor not found."
grep -q 'finish_clip()' "$TARGET" || fail "Expected finish_clip() cleanup function not found."

say "BACKUP TARGET"
mkdir -p "$(dirname "$BACKUP")" "$REPO/tools"
cp -p "$TARGET" "$BACKUP"
printf 'Backup: %s\n' "$BACKUP"
cp -p "$SELF" "$REPO/$STEP_REL"
printf '[OK] Step script copied to %s\n' "$STEP_REL"

say "PATCH WITH GUARDED REPLACEMENTS"
python3 - "$TARGET" <<'PY'
from pathlib import Path
import re, sys
p = Path(sys.argv[1])
s = p.read_text()
old = '''    host_send lima pf-start "$PORT"
    echo "Waiting for Lima to forward guest port $PORT to the Mac (up to 45 s)..."
    printf '$ curl -s -m 3 http://127.0.0.1:%s/info   # repeated\\n' "$PORT"
    OKF=0; for i in $(seq 1 15); do curl -s -m 3 "http://127.0.0.1:$PORT/info" 2>/dev/null | grep -q bge-small && { OKF=1; break; }; sleep 3; done
'''
new = '''    host_send lima pf-start "$PORT"
    # Lima's generated SSH config enables ControlMaster by default. The explicit
    # no-multiplexing options below were tested successfully on this Lima instance.
    LIMA_SSH_CONFIG="$(limactl list --format '{{.SSHConfigFile}}' "$LIMA" 2>/dev/null || true)"
    LIMA_SSH_HOST="lima-$LIMA"
    LIMA_SSH_TUNNEL_LOG="$STAGE/lima-ssh-tunnel.log"
    if [ -z "$LIMA_SSH_CONFIG" ] || [ ! -f "$LIMA_SSH_CONFIG" ]; then
      echo "ERROR: Lima-generated SSH config not found: ${LIMA_SSH_CONFIG:-<empty>}"
      OKF=0
    else
      printf '$ ssh -F %s -o ControlMaster=no -o ControlPath=none -N -L 127.0.0.1:%s:127.0.0.1:%s %s\\n' "$LIMA_SSH_CONFIG" "$PORT" "$PORT" "$LIMA_SSH_HOST"
      ssh -F "$LIMA_SSH_CONFIG" -o BatchMode=yes -o ExitOnForwardFailure=yes -o ConnectTimeout=8 \\
        -o ControlMaster=no -o ControlPath=none -N \\
        -L "127.0.0.1:$PORT:127.0.0.1:$PORT" "$LIMA_SSH_HOST" \\
        >"$LIMA_SSH_TUNNEL_LOG" 2>&1 </dev/null &
      LIMA_SSH_TUNNEL_PID=$!
      echo "SSH tunnel PID: $LIMA_SSH_TUNNEL_PID"
      echo "Waiting for the explicit SSH tunnel to reach TEI from the Mac (up to 45 s)..."
      printf '$ curl -s -m 3 http://127.0.0.1:%s/info   # repeated through SSH\\n' "$PORT"
      OKF=0
      for i in $(seq 1 15); do
        if ! kill -0 "$LIMA_SSH_TUNNEL_PID" 2>/dev/null; then break; fi
        curl -s -m 3 "http://127.0.0.1:$PORT/info" 2>/dev/null | grep -q bge-small && { OKF=1; break; }
        sleep 3
      done
      if [ "$OKF" != 1 ] && [ -s "$LIMA_SSH_TUNNEL_LOG" ]; then
        echo "SSH tunnel diagnostic (last 30 lines):"
        tail -30 "$LIMA_SSH_TUNNEL_LOG"
      fi
    fi
'''
if s.count(old) != 1:
    raise SystemExit(f"expected exactly one original auto-forward block, found {s.count(old)}")
s = s.replace(old, new, 1)
# Add an idempotent cleanup helper and call it from finish_clip (including trap/error paths).
marker = 'finish_clip() {'
if s.count(marker) != 1:
    raise SystemExit(f"expected exactly one finish_clip() definition, found {s.count(marker)}")
helper = '''LIMA_SSH_TUNNEL_PID=""
stop_lima_ssh_tunnel() {
  if [ -n "${LIMA_SSH_TUNNEL_PID:-}" ]; then
    printf '$ kill %s  # this measurement run SSH tunnel only\\n' "$LIMA_SSH_TUNNEL_PID"
    kill "$LIMA_SSH_TUNNEL_PID" 2>/dev/null || true
    wait "$LIMA_SSH_TUNNEL_PID" 2>/dev/null || true
    LIMA_SSH_TUNNEL_PID=""
  fi
}

'''
s = s.replace(marker, helper + marker + '\n  stop_lima_ssh_tunnel', 1)
# Explicit normal-path cleanup immediately before stopping guest kubectl port-forward.
stop_anchor = '    host_send lima pf-stop\n'
if s.count(stop_anchor) != 1:
    raise SystemExit(f"expected exactly one normal-path Lima pf-stop call, found {s.count(stop_anchor)}")
s = s.replace(stop_anchor, '    stop_lima_ssh_tunnel\n' + stop_anchor, 1)
# Fail-closed assertions: the old auto-forward assumption must be gone, and new options present.
if 'Waiting for Lima to forward guest port' in s:
    raise SystemExit('old automatic-forwarding wait remains')
for token in ('ControlMaster=no', 'ControlPath=none', 'LIMA_SSH_TUNNEL_PID=$!', 'stop_lima_ssh_tunnel'):
    if token not in s:
        raise SystemExit(f'missing expected patched token: {token}')
p.write_text(s)
PY

say "VALIDATE PATCH"
bash -n "$TARGET" || { cp -p "$BACKUP" "$TARGET"; fail "bash -n failed; restored backup."; }
git -C "$REPO" diff --check -- "$TARGET_REL" || { cp -p "$BACKUP" "$TARGET"; fail "git diff --check failed; restored backup."; }
grep -nE 'LIMA_SSH_CONFIG|ControlMaster=no|ControlPath=none|stop_lima_ssh_tunnel|host_send lima pf-(start|stop)' "$TARGET"

say "SECRET SCAN — CHANGED FILES ONLY"
if git -C "$REPO" diff -- "$TARGET_REL" | grep -Eiq '(AKIA[0-9A-Z]{16}|-----BEGIN (RSA|EC|OPENSSH|PRIVATE) KEY-----|xox[baprs]-[A-Za-z0-9-]{10,}|gh[pousr]_[A-Za-z0-9]{20,})'; then
  cp -p "$BACKUP" "$TARGET"
  fail "Recognised credential pattern in patch; restored backup."
fi
echo "[OK] No recognised credential patterns in patch."

say "REVIEW PATCH SUMMARY"
git -C "$REPO" diff --stat -- "$TARGET_REL"
git -C "$REPO" diff -- "$TARGET_REL"

say "COMMIT THIS STEP ONLY"
git -C "$REPO" add -- "$TARGET_REL" "$STEP_REL"
git -C "$REPO" -c user.name=RunShore -c user.email=linick@runshore.co.uk \
  commit -m "RAG M2.5: use explicit SSH tunnel to Lima TEI" -- "$TARGET_REL" "$STEP_REL"

say "VERIFY EXACT COMMIT CONTENTS"
ACTUAL="$(git -C "$REPO" diff-tree --no-commit-id --name-only -r HEAD | LC_ALL=C sort)"
EXPECTED="$(printf '%s\n%s\n' "$STEP_REL" "$TARGET_REL" | LC_ALL=C sort)"
printf '%s\n' "$ACTUAL"
[ "$ACTUAL" = "$EXPECTED" ] || fail "Commit contains unexpected paths. Inspect immediately."
echo "[OK] Commit contains exactly the measurement script and this step script."
printf 'Commit: %s\n' "$(git -C "$REPO" rev-parse --short HEAD)"
printf 'Log: %s\n' "$LOG"
if command -v pbcopy >/dev/null 2>&1; then pbcopy < "$LOG"; echo '[OK] Report copied to clipboard.'; fi
