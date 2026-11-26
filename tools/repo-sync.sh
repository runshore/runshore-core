#!/usr/bin/env bash
# shellcheck disable=SC1090
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
###############################################################################
# tools/repo-sync.sh  -  RunShore 2 repository sync (Mac -> GitHub -> Linux VM, Windows laptop)
#
# WHERE TO RUN : on the Mac, in Terminal. It reaches the Linux Lima VM
#                (limactl shell runshore-linux) and the Windows WSL2 distro
#                (ssh runshore-laptop -> wsl.exe) by itself.
# HOW          : bash ~/runshore-v2/tools/repo-sync.sh
# DOCS         : docs/repo-sync/README.md
#
# MODEL
#   GitHub runshore/runshore-v2 (private) is the hub. ONE branch: main.
#     Mac      every change is made here first; commits and pushes main
#     Linux    pulls main (fast-forward only); never commits
#     Windows  pulls main (fast-forward only); never commits
#   Machine values (users, paths, addresses) come from local/machines.env (never committed).
#   The Linux VM and the laptop reach GitHub with their own RunShore 2 deploy key, through
#   the ssh name 'github-runshore-v2' (set up by runshore-v2-machines.sh).
#
# WHAT ONE RUN DOES (idempotent: re-running is always safe)
#   0. Checks this is RunShore 2 and that the Lima VM and the laptop can be reached.
#   1. Mac: must be on 'main'. SECRETS GUARD: stops if any credential-type file
#      (.env, wp-config.php, keys, .tfvars, kubeconfig...) is tracked or about to be.
#      Uncommitted work is listed and committed only after you type y. Then main is pushed.
#   2. Linux, then 3. Windows - in each copy:
#        - must be on 'main' with origin = the RunShore 2 repo (never switches or rewires)
#        - git fetch origin
#        - local edits byte-identical to GitHub's main are copied to
#          logs/repo-sync/dropped-<time>/ and dropped; ANY other local change stops that
#          machine, unchanged
#        - fast-forward to origin/main (never merges, never force)
#   Nothing is rebuilt or restarted: RunShore 2 is not running on Linux/Windows yet
#   (RunShore 1 is). A rebuild step is added when RunShore 2 starts running there.
#
# OUTPUT : logs/repo-sync/repo-sync-<time>.log in the Mac repo (git-ignored),
#          also copied to the clipboard.
###############################################################################
set -u
TRANSPORT="${RS_TRANSPORT:-remote}"        # 'local' = self-test on one machine
SECRET_RE='(^|/)\.env$|(^|/)wp-config\.php$|\.pem$|(^|/)id_(rsa|ed25519|ecdsa)$|\.p12$|\.pfx$|(^|/)\.?credentials(\.json)?$|(^|/)[^/]*\.tfvars$|(^|/)secrets\.env$|\.kubeconfig$|(^|/)machines\.env$'
# Documented exceptions (no secrets inside):
#   IDURAR frontend .env - URLs only, ships with IDURAR's own source
SECRET_ALLOW='^tools/client-apps/idurar/application/frontend/\.env$'
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAC_REPO="${RS_MAC_REPO:-$(cd "$SELF_DIR/.." && pwd)}"
BRANCH="main"
SLUG="${RS_REPO_SLUG:-runshore/runshore-v2}"
MACHINE_URL="${RS2_URL:-git@github-runshore-v2:${SLUG}.git}"   # how the Linux VM and laptop reach GitHub
LIMA_VM="runshore-linux"; LINUX_REPO="${RS_LINUX_REPO:?set in local/machines.env}"
WIN_HOST="runshore-laptop"; DISTRO="RunShore-Ubuntu-24.04"; WIN_USER="${RS_WIN_USER:?set in local/machines.env}"
WIN_REPO="${RS_WIN_REPO:?set in local/machines.env}"
TS="$(date +%Y%m%d-%H%M%S)"
LOG_DIR="$MAC_REPO/logs/repo-sync"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/repo-sync-$TS.log"
exec > >(tee "$LOG") 2>&1

step()  { printf '\n==== %s ====\n' "$*"; }
ask()   { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = y ]; }
clean() { tr -d '\000\r' | grep -av -E '^(\*\* (WARNING|This session|The server)|wsl: Failed to start the systemd user session)'; }
res()   { printf '%s\n' "$1" | sed -n 's/^RESULT=//p' | tail -1; }
SUMMARY=()
finish() {
  step "SUMMARY"; printf '%s\n' "${SUMMARY[@]}"
  echo "Log: $LOG"
  command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "Full log copied to the clipboard."
  exit "${1:-0}"
}
run_linux() {   # $1 = script, rest = args
  local s="$1"; shift
  if [ "$TRANSPORT" = local ]; then printf '%s' "$s" | bash -s -- "$@" 2>&1; return; fi
  echo "+ limactl shell --workdir / $LIMA_VM bash -l -s -- $*"
  printf '%s' "$s" | limactl shell --workdir / "$LIMA_VM" bash -l -s -- "$@" 2>&1
}
run_win() {     # $1 = script, rest = args (no spaces in args)
  local s="$1"; shift
  if [ "$TRANSPORT" = local ]; then printf '%s' "$s" | bash -s -- "$@" 2>&1; return; fi
  local b; b=$(printf '%s' "$s" | base64 | tr -d '\n')
  echo "+ ssh $WIN_HOST wsl.exe -d $DISTRO --user $WIN_USER --exec /bin/bash -lc '<script, base64> $*'"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" \
    "wsl.exe -d $DISTRO --user $WIN_USER --exec /bin/bash -lc \"echo $b | base64 -d | bash -s -- $*\"" 2>&1 | clean
}

# ---- script run in the Linux and Windows copies. Args: repo url time branch
PULL_SCRIPT=$(cat <<'EOF2'
R="$1"; URL="$2"; TS="$3"; B="$4"
run()  { echo "  + $*"; "$@" 2>&1 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
fail() { echo "RESULT=FAIL $*"; exit 0; }
cd "$R" 2>/dev/null || fail "repo not found: $R (run runshore-v2-machines.sh first)"
echo "  machine: $(hostname)   repo: $R"
CUR=$(git rev-parse --abbrev-ref HEAD)
[ "$CUR" = "$B" ] || fail "checked out branch is '$CUR', expected '$B' (not switching branches for you)"
[ "$(git remote get-url origin 2>/dev/null)" = "$URL" ] || fail "origin is '$(git remote get-url origin 2>/dev/null)', expected $URL (not rewiring it for you)"
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15"
run git fetch origin || fail "git fetch origin failed (GitHub access? deploy key?)"
BEFORE=$(git rev-parse --short HEAD)
DROP=(); BAD=()
while IFS= read -r L; do
  [ -n "$L" ] || continue; F="${L:3}"
  W=$(git rev-parse -q --verify "origin/$B:$F" 2>/dev/null || true)
  if [ -n "$W" ] && [ -f "$F" ] && [ "$(git hash-object -- "$F")" = "$W" ]; then DROP+=("$F"); else BAD+=("$L"); fi
done < <(git status --porcelain)
if [ "${#BAD[@]}" -gt 0 ]; then
  echo "  local changes that are not on GitHub (left as they are):"; printf '      %s\n' "${BAD[@]}"
  fail "local changes; commit them on the Mac instead, then remove them here"
fi
if [ "${#DROP[@]}" -gt 0 ]; then
  D="logs/repo-sync/dropped-$TS"; mkdir -p "$D"
  for F in "${DROP[@]}"; do mkdir -p "$D/$(dirname "$F")"; cp -p "$F" "$D/$F"; git checkout -q -- "$F"; done
  echo "  ${#DROP[@]} local file(s) already identical to GitHub: copied to $D and dropped"
fi
run git merge --ff-only "origin/$B" || fail "cannot fast-forward to origin/$B (left as it was)"
AFTER=$(git rev-parse --short HEAD)
N=$([ "$BEFORE" = "$AFTER" ] && echo 0 || git diff --name-only "$BEFORE" "$AFTER" | wc -l | tr -d ' ')
echo "  $B: $BEFORE -> $AFTER ($N files changed)"
echo "RESULT=OK $BEFORE->$AFTER"
EOF2
)

echo "RunShore 2 repo sync  $TS"
echo "  hub    : github.com/$SLUG   branch $BRANCH"
echo "  Mac    : $MAC_REPO"
echo "  Linux  : $LIMA_VM:$LINUX_REPO"
echo "  Windows: $WIN_HOST/$DISTRO:$WIN_REPO"
echo "  It pushes to GitHub from the Mac only. It never force-pushes, never switches branches, never restarts anything."
ask "Go ahead?" || { echo "Stopped. Nothing was changed."; exit 0; }

step "0. Checks"
cd "$MAC_REPO" || { SUMMARY+=("Mac : repo not found $MAC_REPO"); finish 1; }
if [ "$(git config --get runshore2.import 2>/dev/null)" != true ] && ! grep -q '^2\.' VERSION 2>/dev/null; then
  echo "  $MAC_REPO is not RunShore 2 (no VERSION 2.x). Use RunShore 1's own repo-sync for RunShore 1."
  SUMMARY+=("Mac : STOPPED (not RunShore 2)"); finish 1
fi
echo "  RunShore 2 $(cat VERSION 2>/dev/null)"
LINUX_OK=yes; WIN_OK=yes
if [ "$TRANSPORT" != local ]; then
  echo "+ limactl list --format '{{.Status}}' $LIMA_VM"
  [ "$(limactl list --format '{{.Status}}' "$LIMA_VM" 2>/dev/null)" = Running ] && echo "  Lima VM: OK" || { echo "  Lima VM: NOT running (limactl start $LIMA_VM)"; LINUX_OK=no; }
  echo "+ ssh $WIN_HOST echo ok"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" "echo ok" >/dev/null 2>&1 && echo "  Windows laptop: OK" || { echo "  Windows laptop: NOT reachable (awake? online?)"; WIN_OK=no; }
fi

step "1. Mac: $BRANCH -> GitHub"
CUR=$(git rev-parse --abbrev-ref HEAD)
[ "$CUR" = "$BRANCH" ] || { echo "  Mac is on '$CUR', expected '$BRANCH' (not switching branches for you)."; SUMMARY+=("Mac : STOPPED (branch $CUR)"); finish 1; }
echo "+ secrets guard: git ls-files -c -o --exclude-standard | grep <credential-file names>"
SEC=$(git ls-files -c -o --exclude-standard | grep -E "$SECRET_RE" | grep -vE "$SECRET_ALLOW" || true)
if [ -n "$SEC" ]; then
  echo "  These look like credential files and are tracked by git (or would be by 'git add -A'):"
  printf '%s\n' "$SEC" | sed 's/^/    /'
  echo "  Not committing or pushing. Add them to .gitignore and 'git rm --cached' them (see docs/repo-sync/README.md)."
  SUMMARY+=("Mac : STOPPED by secrets guard"); finish 1
fi
echo "  no credential files tracked"
if [ -n "$(git status --porcelain)" ]; then
  echo "+ git status --short"; git status --short | sed 's/^/    /'
  if ask "Commit ALL of the above on '$BRANCH' as 'repo-sync: Mac working tree at $TS'?"; then
    echo "+ git add -A && git commit"
    git add -A && git commit -q -m "repo-sync: Mac working tree at $TS" -m "$(git diff --cached --name-status)" \
      && git log --oneline -1 | sed 's/^/    /' || { SUMMARY+=("Mac : FAIL commit"); finish 1; }
  else echo "  Not committed. Stopping: the sync only ships committed work."; SUMMARY+=("Mac : stopped (uncommitted work)"); finish 1; fi
else echo "  working tree clean"; fi
echo "+ git push -u origin $BRANCH"
if GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15" git push -u origin "$BRANCH" 2>&1 | sed 's/^/    /'; [ "${PIPESTATUS[0]}" -eq 0 ]; then
  SUMMARY+=("Mac     $BRANCH : OK $(git rev-parse --short HEAD) pushed")
else SUMMARY+=("Mac     $BRANCH : FAIL push (GitHub has newer $BRANCH? fetch and check)"); finish 1; fi

step "2. Linux: pull $BRANCH"
if [ "$LINUX_OK" = yes ]; then OUT=$(run_linux "$PULL_SCRIPT" "$LINUX_REPO" "$MACHINE_URL" "$TS" "$BRANCH"); echo "$OUT"; R=$(res "$OUT")
  SUMMARY+=("Linux   $BRANCH : ${R:-FAIL no result}"); else SUMMARY+=("Linux   $BRANCH : skipped (not reachable)"); fi
step "3. Windows: pull $BRANCH"
if [ "$WIN_OK" = yes ]; then OUT=$(run_win "$PULL_SCRIPT" "$WIN_REPO" "$MACHINE_URL" "$TS" "$BRANCH"); echo "$OUT"; R=$(res "$OUT")
  SUMMARY+=("Windows $BRANCH : ${R:-FAIL no result}"); else SUMMARY+=("Windows $BRANCH : skipped (not reachable)"); fi

if printf '%s\n' "${SUMMARY[@]}" | grep -qE ': (FAIL|STOPPED|skipped)'; then finish 1; fi
finish 0
