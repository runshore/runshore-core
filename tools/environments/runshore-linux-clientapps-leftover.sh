#!/usr/bin/env bash
###############################################################################
# tools/environments/runshore-linux-clientapps-leftover.sh
# WHERE TO RUN: the Mac (Terminal). It reaches the Linux Lima VM itself (limactl shell runshore-linux).
#
# repo-sync stopped on Linux: untracked tools/client-apps/ (the client apps moved to apps/ on 14 Nov;
# this is the old copy left behind on Linux -- Linux never commits, so repo-sync will not touch it).
#   1. show      size, file count, top level and git status of tools/client-apps on Linux
#   2. compare   every file with its new home apps/<same path> on GitHub's main:
#                identical / different / only on Linux (node_modules, venv, __pycache__, runtime
#                and logs are counted, not listed)
#   3. move      after y: the folder goes OUT of the repo to ~/runshore-v2-leftovers/ on Linux
#                (nothing deleted; move it back any time)
#   4. sync      after y: runs tools/repo-sync.sh again so Linux fast-forwards to main
# Output is saved to logs/repo-sync/ and copied to the clipboard.
###############################################################################
set -uo pipefail
REPO="$HOME/runshore-v2"; cd "$REPO" || { echo "[FAIL] run this on the Mac"; exit 1; }
[ -f local/machines.env ] && . local/machines.env
LINUX_REPO="${RS_LINUX_REPO:?RS_LINUX_REPO is not set in local/machines.env}"
VM="runshore-linux"
LOG_DIR="$REPO/logs/repo-sync"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/linux-clientapps-leftover-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1
finish() { echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to the clipboard)"; }
trap finish EXIT
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = y ]; }
onlinux() {  # onlinux <step> : runs the matching part of the remote script on the VM
  echo "+ limactl shell --workdir / $VM bash -l -s -- $LINUX_REPO $1"
  printf '%s' "$REMOTE" | limactl shell --workdir / "$VM" bash -l -s -- "$LINUX_REPO" "$1" 2>&1
}
REMOTE='
set -uo pipefail
R="$1"; STEP="$2"; D="tools/client-apps"
cd "$R" || { echo "[FAIL] $R not found on Linux"; exit 1; }
SKIP="/(node_modules|venv|\.venv|__pycache__|runtime|logs|target|\.git)/"
case "$STEP" in
show)
  [ -e "$D" ] || { echo "[OK] $D is not there (nothing to do)"; exit 3; }
  echo "  + du -sh $D";              du -sh "$D" | sed "s/^/    /"
  echo "  + find $D -type f | wc -l"; echo "    $(find "$D" -type f | wc -l) files"
  echo "  + ls $D";                  ls "$D" | sed "s/^/    /"
  echo "  + git status --short (whole repo)"; git status --short | sed "s/^/    /"
  echo "  + git fetch origin -q";     git fetch origin -q 2>&1 | sed "s/^/    /"
  ;;
compare)
  same=0; diff=0; only=0; gen=0; listed=0
  while IFS= read -r f; do
    rel="${f#$D/}"
    if printf "%s" "/$rel" | grep -Eq "$SKIP"; then gen=$((gen+1)); continue; fi
    blob="$(git rev-parse -q --verify "origin/main:apps/$rel" 2>/dev/null)"
    if [ -z "$blob" ]; then only=$((only+1)); [ $listed -lt 40 ] && { echo "    only on Linux : $f"; listed=$((listed+1)); }
    elif [ "$(git hash-object "$f")" = "$blob" ]; then same=$((same+1))
    else diff=$((diff+1)); [ $listed -lt 40 ] && { echo "    different     : $f   (vs apps/$rel)"; listed=$((listed+1)); }
    fi
  done < <(find "$D" -type f | sort)
  echo "  identical to apps/ on GitHub : $same"
  echo "  different from apps/         : $diff"
  echo "  only on Linux                : $only"
  echo "  generated (node_modules, venv, runtime, logs ...): $gen (not compared)"
  ;;
move)
  ts="$(date +%Y%m%d-%H%M%S)"; dest="$HOME/runshore-v2-leftovers/tools-client-apps-$ts"
  mkdir -p "$HOME/runshore-v2-leftovers"
  echo "  + mv $R/$D $dest"
  mv "$D" "$dest" || { echo "[FAIL] move failed; nothing changed"; exit 1; }
  rmdir tools 2>/dev/null || true
  echo "[OK] moved to $dest (not deleted)"
  echo "  + git status --short"; git status --short | sed "s/^/    /"
  [ -z "$(git status --short)" ] && echo "[OK] Linux working tree is clean" || echo "[WARN] other local changes remain (listed above)"
  ;;
esac
'
echo "== Linux leftover tools/client-apps == $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "   Where: Mac -> Linux VM $VM, repo $LINUX_REPO"
echo "+ limactl list --format '{{.Status}}' $VM"
[ "$(limactl list --format '{{.Status}}' "$VM" 2>/dev/null)" = Running ] || { echo "[FAIL] the Lima VM is not running (limactl start $VM)"; exit 1; }

echo; echo "== 1/4 What is there =="
onlinux show; rc=$?
[ $rc -eq 3 ] && { echo "[DONE] nothing to move"; exit 0; }

echo; echo "== 2/4 Compare with apps/ on GitHub main =="
onlinux compare

echo; echo "== 3/4 Move it out of the repo =="
echo "   Anything listed as 'only on Linux' or 'different' is kept in the moved folder; nothing is deleted."
ask "Move Linux's tools/client-apps to ~/runshore-v2-leftovers/?" || { echo "[STOP] nothing changed"; exit 0; }
onlinux move

echo; echo "== 4/4 Repo sync =="
if ask "Run tools/repo-sync.sh now so Linux catches up with main? It asks its own questions next."; then
  echo "+ bash tools/repo-sync.sh   (answer its own questions as usual)"
  bash tools/repo-sync.sh
else
  echo "[INFO] run it later: bash ~/runshore-v2/tools/repo-sync.sh"
fi
