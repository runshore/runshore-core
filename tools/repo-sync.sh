#!/usr/bin/env bash
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
###############################################################################
# tools/repo-sync.sh  -  RunShore repository sync (Mac master -> Linux, Windows)
#
# WHERE TO RUN : on the Mac, in Terminal. It reaches the Linux Lima VM
#                (limactl shell runshore-linux) and the Windows WSL2 distro
#                (ssh runshore-laptop -> wsl.exe) by itself.
# HOW          : bash ~/platform-db-macos-rel_v1/tools/repo-sync.sh
# DOCS         : docs/repo-sync/README.md
#
# MODEL
#   GitHub (the RunShore 1 repository) is the hub. One branch per environment:
#     macos      Mac      master/reference - every change is made here first
#     linux-k3s  Linux    receives macos by merge
#     wsl-k3s    Windows  receives macos by merge
#
# WHAT ONE RUN DOES (every step is idempotent - re-running is always safe)
#   0. Checks it can reach the Lima VM and the Windows laptop.
#   1. Windows GitHub access (first run only): SSH key in WSL, github.com host key
#      verified against GitHub's published fingerprint, deploy key with write access
#      on THIS repo only (added by gh CLI if logged in, otherwise you paste it).
#   2. Mac: must be on 'macos'. SECRETS GUARD: stops if any credential-type file
#      (.env, wp-config.php, keys, .tfvars, kubeconfig...) is tracked or about to be.
#      Uncommitted work is listed and committed only after you type y.
#      Then 'macos' is pushed to GitHub.
#   3. Linux, then 4. Windows - in each repo:
#        - must be on its own branch (it never switches branches for you)
#        - adds 'origin' if missing; refuses if origin points elsewhere
#        - git fetch origin
#        - local uncommitted edits that are byte-identical to what macos already has
#          are copied to logs/repo-sync/dropped-<time>/ and dropped (they arrive in
#          the merge); ANY other local change stops the sync for that repo, unchanged
#        - catches up with its own branch on GitHub (fast-forward only)
#        - merges origin/macos; on conflict: merge --abort, repo back as it was
#        - a file macos stopped tracking AND now git-ignores (e.g. a local .env) keeps
#          its local copy instead of being deleted by the merge
#        - pushes its branch to GitHub
#        - if the merge changed the Go backend (ui/backend/): rebuilds it on that machine
#          (go vet + tests -> build with backup -> swap only on success ->
#          systemctl restart runshore-stack -> UI must answer 200 within 120 s).
#          A failed test keeps the old binary. Off: RUNSHORE_SYNC_REBUILD=off.
#          RUNSHORE_TEST_SKIP=<TestName> skips one named test (logged).
#   It restarts RunShore on Linux/Windows ONLY for a backend rebuild. The Mac is never
#   rebuilt (changes start there; build and test it yourself). Never touches 'master',
#   never force-pushes.
#
# OUTPUT : logs/repo-sync/repo-sync-<time>.log in the Mac repo (git-ignored),
#          also copied to the clipboard.
###############################################################################
set -u

TS=$(date +%Y%m%d-%H%M%S)
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- configuration (env vars override, used by the self-test) --------------
REPO_SLUG="${RS_REPO_SLUG:-runshore/runshore-v2}"
GH_URL="${RS_GH_URL:-git@github.com:${REPO_SLUG}.git}"
MASTER="macos"
MAC_REPO="${RS_MAC_REPO:-$(cd "$SELF_DIR/.." && pwd)}"
LIMA_VM="runshore-linux"
LINUX_REPO="${RS_LINUX_REPO:?set in local/machines.env}"; LINUX_BRANCH="linux-k3s"
WIN_HOST="runshore-laptop"; DISTRO="RunShore-Ubuntu-24.04"; WIN_USER="${RS_WIN_USER:?set in local/machines.env}"
WIN_REPO="${RS_WIN_REPO:?set in local/machines.env}"; WIN_BRANCH="wsl-k3s"
TRANSPORT="${RS_TRANSPORT:-remote}"        # 'local' = self-test on one machine
REBUILD="${RUNSHORE_SYNC_REBUILD:-on}"     # off = merge only, no backend rebuild
SKIPT="$(printf '%s' "${RUNSHORE_TEST_SKIP:-}" | tr -cd 'A-Za-z0-9_|')"
GITHUB_ED25519_FP="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"
# Files that must never be in git (credential-type names). Checked on the Mac before commit/push.
SECRET_RE='(^|/)\.env$|(^|/)wp-config\.php$|\.pem$|(^|/)id_(rsa|ed25519|ecdsa)$|\.p12$|\.pfx$|(^|/)\.?credentials(\.json)?$|(^|/)[^/]*\.tfvars$|(^|/)secrets\.env$|\.kubeconfig$'
# Documented exceptions (no secrets inside):
#   IDURAR frontend .env - URLs only, ships with IDURAR's own source
SECRET_ALLOW='^tools/client-apps/idurar/application/frontend/\.env$'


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

# ---- transports: run a bash script (stdin/base64) in Linux or Windows -------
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

run_win_root() { # $1 = script (runs as root inside WSL)
  local s="$1"; shift
  if [ "$TRANSPORT" = local ]; then printf '%s' "$s" | bash -s -- "$@" 2>&1; return; fi
  local b; b=$(printf '%s' "$s" | base64 | tr -d '\n')
  echo "+ ssh $WIN_HOST wsl.exe -d $DISTRO --user root --exec /bin/bash -c '<restart + checks, base64>'"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" \
    "wsl.exe -d $DISTRO --user root --exec /bin/bash -c \"echo $b | base64 -d | bash\"" 2>&1 | clean
}
run_linux_root() {
  local s="$1"; shift
  if [ "$TRANSPORT" = local ]; then printf '%s' "$s" | bash -s -- "$@" 2>&1; return; fi
  echo "+ limactl shell --workdir / $LIMA_VM sudo bash -s   (restart + checks as root)"
  printf '%s' "$s" | limactl shell --workdir / "$LIMA_VM" sudo bash -s 2>&1
}

# ---- backend rebuild (same steps as the tested runshore-rebuild-backend.sh). Args: repo ts skip
BUILD_SCRIPT=$(cat <<'EOF'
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
CHECK_SCRIPT=$(cat <<'EOF'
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
rebuild_env() {   # <label> <linux|windows> <repo>
  local out r
  if [ "$REBUILD" = off ]; then echo "  Go backend changed, but RUNSHORE_SYNC_REBUILD=off -> not rebuilt"; SUMMARY+=("$1 backend : NOT rebuilt (RUNSHORE_SYNC_REBUILD=off)"); return; fi
  echo; echo "  ---- $1: rebuild the Go backend ----"
  [ -n "$SKIPT" ] && echo "  !! test skipped by request: $SKIPT"
  if [ "$2" = linux ]; then out=$(run_linux "$BUILD_SCRIPT" "$3" "$TS" "$SKIPT"); else out=$(run_win "$BUILD_SCRIPT" "$3" "$TS" "$SKIPT"); fi
  echo "$out"; r=$(res "$out")
  if [ "$r" = BUILT ]; then
    if [ "$2" = linux ]; then out=$(run_linux_root "$CHECK_SCRIPT"); else out=$(run_win_root "$CHECK_SCRIPT"); fi
    echo "$out"; r=$(res "$out")
  fi
  SUMMARY+=("$1 backend : ${r:-NO_ANSWER}")
  [ "$r" = OK ] || SUMMARY+=("        -> after fixing: bash tools/environments/runshore-rebuild-backend.sh (a re-sync will not retry)")
}

# ---- script run inside WSL: GitHub key + host key + ssh config. Args: url comment
KEY_SCRIPT=$(cat <<'EOF'
set -u
URL="$1"; C="$2"; K="$HOME/.ssh/runshore_github_ed25519"; FP="__FP__"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
if [ -f "$K" ]; then echo "  key exists: $K (kept)"
else echo "  + ssh-keygen -q -t ed25519 -N '' -f $K -C $C"; ssh-keygen -q -t ed25519 -N "" -f "$K" -C "$C"; fi
if ssh-keygen -F github.com >/dev/null 2>&1; then echo "  github.com already in known_hosts"
else
  echo "  + ssh-keyscan -t ed25519 github.com   (then fingerprint check)"
  KS=$(ssh-keyscan -t ed25519 github.com 2>/dev/null); GOT=$(printf '%s\n' "$KS" | ssh-keygen -lf - | awk '{print $2}')
  [ "$GOT" = "$FP" ] || { echo "RESULT=FAIL github.com fingerprint '$GOT' is not GitHub's published $FP"; exit 0; }
  printf '%s\n' "$KS" >> "$HOME/.ssh/known_hosts"; echo "  github.com host key verified ($GOT) and added"
fi
if grep -q runshore_github_ed25519 "$HOME/.ssh/config" 2>/dev/null; then echo "  ~/.ssh/config already uses the key"
else printf '\nHost github.com\n  IdentityFile %s\n  IdentitiesOnly yes\n' "$K" >> "$HOME/.ssh/config"
     chmod 600 "$HOME/.ssh/config"; echo "  + added 'Host github.com / IdentityFile $K' to ~/.ssh/config"; fi
echo "PUBKEY=$(cat "$K.pub")"
if GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15" git ls-remote "$URL" >/dev/null 2>&1
then echo "ACCESS=OK"; else echo "ACCESS=NO"; fi
echo "RESULT=OK"
EOF
)
KEY_SCRIPT=${KEY_SCRIPT//__FP__/$GITHUB_ED25519_FP}

# ---- script run in Linux / Windows repo. Args: repo branch url timestamp master
SYNC_SCRIPT=$(cat <<'EOF'
set -u
R="$1"; B="$2"; URL="$3"; TS="$4"; M="$5"
run()  { echo "  + $*"; "$@" 2>&1 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
fail() { echo "RESULT=FAIL $*"; exit 0; }
cd "$R" 2>/dev/null || fail "repo not found: $R"
echo "  machine: $(hostname)   repo: $R"
ID=(); git config user.email >/dev/null || ID=(-c user.name="RunShore repo-sync" -c user.email="repo-sync@runshore.local")
CUR=$(git rev-parse --abbrev-ref HEAD)
[ "$CUR" = "$B" ] || fail "checked out branch is '$CUR', expected '$B' (not switching branches for you)"
if ! git remote get-url origin >/dev/null 2>&1; then run git remote add origin "$URL"
elif [ "$(git remote get-url origin)" != "$URL" ]; then fail "origin is $(git remote get-url origin), expected $URL"; fi
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15"
run git fetch origin || fail "git fetch origin failed (GitHub access?)"
git rev-parse -q --verify "origin/$M" >/dev/null || fail "origin/$M is not on GitHub yet"
BEFORE=$(git rev-parse --short HEAD)
DROP=(); BAD=()
while IFS= read -r L; do
  [ -n "$L" ] || continue; F="${L:3}"
  W=$(git rev-parse -q --verify "origin/$M:$F" 2>/dev/null || true)
  if [ -n "$W" ] && [ -f "$F" ] && [ "$(git hash-object -- "$F")" = "$W" ]; then DROP+=("$F"); else BAD+=("$L"); fi
done < <(git status --porcelain)
if [ ${#BAD[@]} -gt 0 ]; then
  echo "  local changes that $M does NOT already have:"; printf '      %s\n' "${BAD[@]}"
  fail "uncommitted local work - commit or move it first. Nothing changed."
fi
for F in "${DROP[@]}"; do
  K="$R/logs/repo-sync/dropped-$TS/$F"; mkdir -p "$(dirname "$K")"; cp -p -- "$F" "$K"
  echo "  local edit of $F is identical to origin/$M -> copy kept in logs/repo-sync/dropped-$TS/, dropped"
  if git cat-file -e "HEAD:$F" 2>/dev/null; then run git checkout -- "$F"; else run rm -f -- "$F"; fi
done
if git rev-parse -q --verify "origin/$B" >/dev/null && ! git merge-base --is-ancestor "origin/$B" HEAD; then
  git merge-base --is-ancestor HEAD "origin/$B" || fail "local $B and origin/$B have diverged - resolve by hand"
  run git merge --ff-only "origin/$B" || fail "fast-forward to origin/$B failed"
fi
KD="$R/logs/repo-sync/kept-$TS"; KL=()
while IFS= read -r F; do [ -f "$F" ] || continue; mkdir -p "$KD/$(dirname "$F")"; cp -p -- "$F" "$KD/$F"; KL+=("$F")
done < <(git diff --name-only --diff-filter=D "$(git merge-base HEAD "origin/$M")" "origin/$M")
if git merge-base --is-ancestor "origin/$M" HEAD; then echo "  already contains origin/$M -> nothing to merge"
elif ! run git "${ID[@]}" merge --no-edit "origin/$M"; then
  echo "  conflicting files:"; git diff --name-only --diff-filter=U | sed 's/^/      /'
  run git merge --abort; fail "merge conflict with origin/$M - merge aborted, $B is back at $(git rev-parse --short HEAD)"
fi
for F in "${KL[@]}"; do
  if [ ! -e "$F" ] && git check-ignore -q -- "$F"; then mkdir -p "$(dirname "$F")"; cp -p -- "$KD/$F" "$F"
    echo "  $F: $M stopped tracking it and git now ignores it -> local copy kept (untracked)"; fi
done
AFTER=$(git rev-parse --short HEAD)
run git push -u origin "$B" || fail "git push origin $B failed"
N=$(git diff --name-only "$BEFORE" "$AFTER" | wc -l | tr -d ' ')
echo "  $B: $BEFORE -> $AFTER ($N files changed)"
git diff --name-only "$BEFORE" "$AFTER" | grep -q '^ui/backend/' && { echo "  Go backend changed in this merge"; echo "BACKEND_CHANGED=1"; }
git diff --name-only "$BEFORE" "$AFTER" | grep -q '^ui/frontend/' && echo "  note: frontend changed -> Vite reloads it by itself"
echo "RESULT=OK $BEFORE->$AFTER"
EOF
)

# =============================================================================
echo "RunShore repo sync  $TS"
echo "  hub    : $GH_URL"
echo "  Mac    : $MAC_REPO  ($MASTER)"
echo "  Linux  : $LIMA_VM:$LINUX_REPO  ($LINUX_BRANCH)"
echo "  Windows: $WIN_HOST/$DISTRO:$WIN_REPO  ($WIN_BRANCH)"
echo "  It pushes to GitHub. It never force-pushes, never touches 'master'."
echo "  It restarts RunShore on Linux/Windows only to rebuild a changed Go backend (RUNSHORE_SYNC_REBUILD=$REBUILD)."
ask "Go ahead?" || { echo "Stopped, nothing changed."; exit 0; }

# ---- 0. reachability ---------------------------------------------------------
step "0. Reachability"
LINUX_OK=yes; WIN_OK=yes; WIN_REACH=yes
if [ "$TRANSPORT" = remote ]; then
  # Read the status first: 'limactl shell' on a stopped VM asks "start it now?" and waits.
  echo "+ limactl list --format '{{.Status}}' $LIMA_VM"
  LST=$(limactl list --format '{{.Status}}' "$LIMA_VM" 2>/dev/null | tail -1)
  if [ "$LST" != Running ]; then
    echo "  Lima VM: ${LST:-not found} -> Linux skipped. Start it with: limactl start $LIMA_VM"; LINUX_OK=no
  else
    echo "+ limactl shell --workdir / $LIMA_VM true   (stdin closed, so it can never wait for input)"
    limactl shell --workdir / "$LIMA_VM" true </dev/null >/dev/null 2>&1 && echo "  Lima VM: OK" || { echo "  Lima VM: Running but shell failed"; LINUX_OK=no; }
  fi
  echo "+ ssh $WIN_HOST echo ok"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST" "echo ok" >/dev/null 2>&1 && echo "  Windows laptop: OK" || { echo "  Windows laptop: NOT reachable (awake? online?)"; WIN_OK=no; WIN_REACH=no; }
else echo "  self-test: local transport"; fi

# ---- 1. Windows GitHub access ------------------------------------------------
step "1. Windows: GitHub access (deploy key, first run only)"
if [ "$TRANSPORT" = local ]; then echo "  self-test: skipped"
elif [ "$WIN_OK" = no ]; then echo "  skipped: laptop not reachable"
else
  OUT=$(run_win "$KEY_SCRIPT" "$GH_URL" "runshore-wsl-$DISTRO"); echo "$OUT" | grep -v '^PUBKEY='
  PUB=$(printf '%s\n' "$OUT" | sed -n 's/^PUBKEY=//p')
  if printf '%s\n' "$OUT" | grep -q '^ACCESS=OK'; then echo "  Windows can already reach GitHub -> nothing to do"
  elif [ -z "$PUB" ]; then echo "  could not create the key"; WIN_OK=no
  else
    TITLE="RunShore WSL $DISTRO ($WIN_HOST)"
    echo "  public key (safe to show): $PUB"
    if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
      TMPK=$(mktemp); printf '%s\n' "$PUB" > "$TMPK"
      echo "+ gh repo deploy-key add <key> -R $REPO_SLUG --allow-write --title \"$TITLE\""
      gh repo deploy-key add "$TMPK" -R "$REPO_SLUG" --allow-write --title "$TITLE" 2>&1 | sed 's/^/      /'; rm -f "$TMPK"
    else
      echo "  gh CLI is not logged in, so add the key by hand:"
      echo "    1. Open https://github.com/$REPO_SLUG/settings/keys/new"
      echo "    2. Title: $TITLE"
      echo "    3. Key:   the 'public key' line above (starts with ssh-ed25519)"
      echo "    4. Tick 'Allow write access', click 'Add key'"
      ask "Done?" || { echo "  Windows skipped."; WIN_OK=no; }
    fi
    if [ "$WIN_OK" = yes ]; then
      sleep 3; OUT=$(run_win "$KEY_SCRIPT" "$GH_URL" "runshore-wsl-$DISTRO")
      printf '%s\n' "$OUT" | grep -q '^ACCESS=OK' && echo "  Windows -> GitHub: OK" || { echo "  Windows -> GitHub: still NO access"; WIN_OK=no; }
    fi
  fi
fi
if [ "$WIN_REACH" = no ]; then SUMMARY+=("Windows GitHub access : SKIPPED (laptop not reachable)")
else SUMMARY+=("Windows GitHub access : $([ "$WIN_OK" = yes ] && echo OK || echo NO)"); fi

# ---- 2. Mac: commit (if asked) and push macos -------------------------------
step "2. Mac: $MASTER -> GitHub"
cd "$MAC_REPO" || { echo "Mac repo missing"; finish 1; }
CUR=$(git rev-parse --abbrev-ref HEAD)
[ "$CUR" = "$MASTER" ] || { echo "  Mac repo is on '$CUR', not '$MASTER'. Switch first; nothing done."; SUMMARY+=("Mac : FAIL wrong branch $CUR"); finish 1; }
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
  if ask "Commit ALL of the above on '$MASTER' as 'repo-sync: Mac working tree at $TS'?"; then
    echo "+ git add -A && git commit"
    git add -A && git commit -q -m "repo-sync: Mac working tree at $TS" -m "$(git diff --cached --name-status)" \
      && git log --oneline -1 | sed 's/^/    /' || { SUMMARY+=("Mac : FAIL commit"); finish 1; }
  else echo "  Not committed. Stopping: the sync only ships committed work."; SUMMARY+=("Mac : stopped (uncommitted work)"); finish 1; fi
else echo "  working tree clean"; fi
echo "+ git push -u origin $MASTER"
if GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15" git push -u origin "$MASTER" 2>&1 | sed 's/^/    /'; [ "${PIPESTATUS[0]}" -eq 0 ]; then
  SUMMARY+=("Mac     $MASTER : OK $(git rev-parse --short HEAD) pushed")
else SUMMARY+=("Mac     $MASTER : FAIL push (GitHub has newer $MASTER? fetch and check)"); finish 1; fi

# ---- 3./4. Linux and Windows -------------------------------------------------
step "3. Linux: merge $MASTER into $LINUX_BRANCH"
if [ "$LINUX_OK" = yes ]; then OUT=$(run_linux "$SYNC_SCRIPT" "$LINUX_REPO" "$LINUX_BRANCH" "$GH_URL" "$TS" "$MASTER"); echo "$OUT"; R=$(res "$OUT")
else R="SKIPPED (not reachable)"; fi
SUMMARY+=("Linux   $LINUX_BRANCH : ${R:-NO_ANSWER}")
[ "${R%% *}" = OK ] && printf '%s\n' "$OUT" | grep -q '^BACKEND_CHANGED=1' && rebuild_env "Linux  " linux "$LINUX_REPO"

step "4. Windows: merge $MASTER into $WIN_BRANCH"
if [ "$WIN_OK" = yes ]; then OUT=$(run_win "$SYNC_SCRIPT" "$WIN_REPO" "$WIN_BRANCH" "$GH_URL" "$TS" "$MASTER"); echo "$OUT"; R=$(res "$OUT")
else R="SKIPPED ($([ "$WIN_REACH" = no ] && echo 'laptop not reachable' || echo 'no GitHub access'))"; fi
SUMMARY+=("Windows $WIN_BRANCH : ${R:-NO_ANSWER}")
[ "${R%% *}" = OK ] && printf '%s\n' "$OUT" | grep -q '^BACKEND_CHANGED=1' && rebuild_env "Windows" windows "$WIN_REPO"

finish 0
