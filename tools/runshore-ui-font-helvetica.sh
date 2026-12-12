#!/usr/bin/env bash
# RUN ON: Mac (reaches the Lima VM runshore-linux itself).
# RunShore UI font: Helvetica Neue (Arial on Windows/Linux), monospace Menlo, weight 600 -> 500.
# Sizes unchanged. Applies to: ~/runshore-v2 (Docker), ~/runshore-v2-containerd (Mac) and
# ~/runshore-v2-containerd in Lima. Each copy: back up src/, edit, npm run build, restore on failure.
set -uo pipefail
TS=$(date +%Y%m%d-%H%M%S)
TOOLS="$(cd "$(dirname "$0")" && pwd)"
XF="$TOOLS/runshore-ui-font-transform.py"
LOG="$HOME/runshore-v2/logs/ui-font/$TS"; mkdir -p "$LOG"
exec > >(tee "$LOG/run.log") 2>&1
run(){ echo "+ $*"; "$@"; }
VM=runshore-linux
declare -a RESULT=()

echo "== RunShore UI font: Helvetica Neue, lighter weights (sizes unchanged) == $TS"
echo "Log: $LOG"
[[ -f "$XF" ]] || { echo "FAIL: $XF missing"; exit 1; }
echo
echo "Copies to change:"
echo "  1. Mac   ~/runshore-v2/ui/frontend            (Docker edition)"
echo "  2. Mac   ~/runshore-v2-containerd/ui/frontend (containerd edition)"
echo "  3. Lima  ~/runshore-v2-containerd/ui/frontend (containerd edition, $VM)"
echo
echo "(Type y and Enter. Do not paste other commands while this waits.)"
read -r -p "Apply? [y/N] " a; [[ "$a" == y ]] || { echo "Nothing changed."; exit 0; }

mac_copy(){ # $1 label  $2 frontend dir
  local label="$1" fe="$2" bk="$LOG/$1-src.tgz"
  echo; echo "=================== $label: $fe ==================="
  [[ -d "$fe/src" ]] || { echo "  [SKIP] not found"; RESULT+=("$label: skipped (not found)"); return; }
  run tar -czf "$bk" -C "$fe" src && echo "  [OK] backup $bk"
  run python3 "$XF" "$fe"
  if [[ ! -d "$fe/node_modules" ]]; then echo "  [WARN] no node_modules; build not run"; RESULT+=("$label: changed, build NOT run (no node_modules)"); return; fi
  echo "+ (cd $fe && npm run build)"
  if (cd "$fe" && npm run build >"$LOG/$label-build.log" 2>&1); then
    tail -3 "$LOG/$label-build.log"; echo "  [OK] build passed"; RESULT+=("$label: changed, build OK")
  else
    tail -25 "$LOG/$label-build.log"; echo "  [FAIL] build failed; restoring src/"
    run rm -rf "$fe/src" && run tar -xzf "$bk" -C "$fe" && echo "  [OK] restored"; RESULT+=("$label: BUILD FAILED, restored")
  fi
}
mac_copy docker-mac "$HOME/runshore-v2/ui/frontend"
mac_copy containerd-mac "$HOME/runshore-v2-containerd/ui/frontend"

label=containerd-lima
echo; echo "=================== $label: $VM:~/runshore-v2-containerd/ui/frontend ==================="
if ! limactl list -q 2>/dev/null | grep -qx "$VM"; then echo "  [SKIP] Lima VM $VM not found"; RESULT+=("$label: skipped (no VM)")
else
  L(){ limactl shell "$VM" -- bash -lc "$1" </dev/null; }
  FE='$HOME/runshore-v2-containerd/ui/frontend'
  if ! L "test -d $FE/src"; then echo "  [SKIP] not found"; RESULT+=("$label: skipped (not found)")
  else
    RBK="/tmp/runshore-ui-font-$TS-src.tgz"
    echo "+ (lima) tar -czf $RBK -C $FE src"; L "tar -czf $RBK -C $FE src" && echo "  [OK] backup (in Lima) $RBK"
    echo "+ (lima) python3 - $FE < $(basename "$XF")"
    limactl shell "$VM" -- bash -lc "python3 - $FE" < "$XF"
    echo "+ (lima) cd $FE && npm run build"
    if L "cd $FE && test -d node_modules && npm run build" >"$LOG/$label-build.log" 2>&1; then
      tail -3 "$LOG/$label-build.log"; echo "  [OK] build passed"; RESULT+=("$label: changed, build OK")
      L "cp $RBK \$HOME/runshore-v2-containerd/logs/ 2>/dev/null; true"
    else
      tail -25 "$LOG/$label-build.log"; echo "  [FAIL] build failed or no node_modules; restoring src/"
      L "rm -rf $FE/src && tar -xzf $RBK -C $FE" && echo "  [OK] restored"; RESULT+=("$label: BUILD FAILED/NOT RUN, restored")
    fi
  fi
fi

echo; echo "=================== RESULT ==================="
for r in "${RESULT[@]}"; do echo "  $r"; done
echo "  Sizes unchanged. Refresh the RunShore page (Cmd+Shift+R) to see Helvetica Neue."
echo "  Log: $LOG"
command -v pbcopy >/dev/null && pbcopy < "$LOG/run.log" && echo "  (output copied to clipboard)"
