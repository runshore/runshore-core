#!/usr/bin/env bash
# runshore-v2-backup-accounts-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Works on ~/runshore-customer-app (the customer site repo) and, through
#               its launcher, on the laptop's customer distro RunShore-Customer-Ubuntu-24.04 only.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-backup-accounts-v1*.sh | head -1)"
#
# WHY : 12 Dec 06:31: RunShore's Backup asks for a dedicated backup account; the customer site never had one
#       (wordpress_app is the application's, runshore_monitor is refused on purpose).
# WHAT: 1. Customer site repo (Mac): new scripts/install/backup_accounts.sh -- a read-only runshore_backup account per
#          running engine (MySQL, PostgreSQL, MongoDB), TLS required, password generated once and kept in
#          ~/.runshore-customer/<engine>-backup.env (0600; the customer's copy is the source of truth; never shown);
#          scripts/customer_site.sh gets stage backup-accounts (setup runs it last). Backup + bash -n; restore on failure.
#       2. Asks, then commits those 2 files (the Mac's own git identity), then asks, then pushes.
#       3. Asks, then runs: bash scripts/customer_site.sh windows install backup-accounts
#          (the launcher sends the commit to the laptop and asks once more; no service is restarted).
# Idempotent: finished steps are skipped on a rerun.
set -u
C="${HOME}/runshore-customer-app"; MAC_REPO="${HOME}/runshore-v2-containerd"
PAY="${MAC_REPO}/tools/ui/payload/backup-accounts-v1"
BRANCH=work/native-wsl2-customer-environment
FILES="scripts/install/backup_accounts.sh scripts/customer_site.sh"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/backup-accounts-v1-${TS}.log"; exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; "$@"; }
ask()  { local a; printf '\n%s\n(Type y and Enter. Do not paste other commands while this waits.) ' "$1"; read -r a </dev/tty; [ "$a" = y ]; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Customer site repo (Mac)"
cd "$C" || { echo "[FAIL] $C not found"; finish 1; }
[ -f "${PAY}/scripts/install/backup_accounts.sh" ] && [ -f "${PAY}/edits.py" ] || { echo "[FAIL] payload missing: ${PAY}"; finish 1; }
run git rev-parse --abbrev-ref HEAD; [ "$(git rev-parse --abbrev-ref HEAD)" = "$BRANCH" ] || { echo "[FAIL] not on $BRANCH"; finish 1; }
run git log -1 --oneline
git diff --cached --quiet || { echo "[STOP] files are already staged in this repo (not ours): nothing changed"; git diff --cached --name-only | sed 's/^/    /'; finish 1; }
if ! git diff --quiet -- scripts/customer_site.sh; then
  if ! grep -q "backup-accounts-v1" scripts/customer_site.sh; then echo "[STOP] scripts/customer_site.sh has other uncommitted changes: nothing changed"; finish 1; fi
fi

step "1. Add the backup-account installer and the launcher stage (backup kept; restored on failure)"
B="logs/backups/backup-accounts-v1-${TS}"; mkdir -p "$B"; run cp -p scripts/customer_site.sh "$B/customer_site.sh"
NEWF=0
if [ -f scripts/install/backup_accounts.sh ]; then
  cmp -s scripts/install/backup_accounts.sh "${PAY}/scripts/install/backup_accounts.sh" && echo "  SKIP  scripts/install/backup_accounts.sh already present" \
    || { echo "[STOP] scripts/install/backup_accounts.sh exists with other content: not overwritten"; finish 1; }
else run cp "${PAY}/scripts/install/backup_accounts.sh" scripts/install/backup_accounts.sh; chmod 755 scripts/install/backup_accounts.sh; NEWF=1; fi
restore() { echo "  [RESTORE] $1"; cp -p "$B/customer_site.sh" scripts/customer_site.sh; [ $NEWF = 1 ] && mv scripts/install/backup_accounts.sh "$B/backup_accounts.sh.removed"; finish 1; }
run python3 "${PAY}/edits.py" "$C" || restore "edit failed"
for f in $FILES; do run bash -n "$f" || restore "bash -n $f"; done
echo "  + secret check (names only): no literal passwords or keys in the 2 files"
if grep -nE '(PASSWORD|SECRET|TOKEN)=[A-Za-z0-9]{8,}|BEGIN [A-Z ]*PRIVATE KEY' $FILES; then restore "secret-like text found"; fi
run git status --short -- $FILES

step "2. Commit and push (asks for each)"
if [ -z "$(git status --porcelain -- $FILES)" ]; then echo "  Already committed."; else
  ask "Commit these 2 files to $BRANCH (your own git identity)?" || { echo "  Not committed. Files stay changed on the Mac (backup in $B)."; finish 0; }
  run git add -- $FILES
  git commit -q -m "Customer site: read-only runshore_backup account per engine (stage backup-accounts)" \
    -m "MySQL, PostgreSQL and MongoDB, TLS required; password made once and kept in ~/.runshore-customer/<engine>-backup.env (0600, never shown); setup runs it last; no service restarted." \
    -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FHkUdvDhRanZtyol7vbLLo" -- $FILES || { echo "[FAIL] commit"; finish 1; }
  run git log -1 --oneline
fi
if [ "$(git rev-parse HEAD)" != "$(git rev-parse "origin/$BRANCH" 2>/dev/null)" ]; then
  if ask "Push $(git rev-parse --short HEAD) to GitHub (origin $BRANCH)?"; then run git push -q origin "$BRANCH" || { echo "[FAIL] push"; finish 1; }; else echo "  Not pushed."; fi
else echo "  GitHub already has $(git rev-parse --short HEAD)."; fi

step "3. Create the accounts on the laptop's customer site"
echo "+ bash scripts/customer_site.sh windows install backup-accounts"
echo "  (sends the committed code to the laptop, asks once more, then runs scripts/install/backup_accounts.sh as root)"
if ask "Run it now?"; then bash scripts/customer_site.sh windows install backup-accounts </dev/tty; else echo "  Skipped. Run it later with the line above."; fi

step "RESULT"
echo "  See STAGE backup-accounts above. Then a backup can be taken without typing a password:"
echo '  bash "$(ls -t ~/Downloads/runshore-v2-customer-backup-run*.sh | head -1)" wordpress-mysql'
finish 0
