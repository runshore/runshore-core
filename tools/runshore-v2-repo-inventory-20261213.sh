#!/usr/bin/env bash
# runshore-v2-repo-inventory-20261213.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches Lima (limactl) and the Windows laptop WSL (ssh runshore-laptop).
# HOW : bash ~/runshore-v2-containerd/tools/runshore-v2-repo-inventory-20261213.sh
#
# READ-ONLY. Changes no file, no index, no ref (git --no-optional-locks; no fetch, no pull, no checkout).
# For each RunShore V2 working tree: root, remote, branch, HEAD, upstream, ahead/behind (last known),
# staged / unstaged / untracked counts and names, stashes, worktrees, and a fingerprint (git hash-object) of
# every changed file so the same path can be compared across machines. GitHub's branch heads come from
# git ls-remote on the Mac (read-only). On Windows the Docker edition's location is not known, so it is
# searched for (WSL homes and C:\Users\<user>, depth 4); the customer distro is only listed, not entered.
set -u
VM=runshore-linux; WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
TS=$(date +%Y%m%d-%H%M%S)
OUT="${HOME}/runshore-v2-containerd/logs/inventory/${TS}"; mkdir -p "${OUT}"
exec > >(tee "${OUT}/inventory.txt") 2>&1
[ -f "${HOME}/runshore-v2-containerd/local/machines.env" ] && . "${HOME}/runshore-v2-containerd/local/machines.env"
WUSER="${RS_WIN_USER:-root}"
hdr() { printf '\n==================== %s ====================\n' "$*"; }

# ---- the inventory body: runs unchanged on the Mac, in Lima and in Windows WSL -----------------------------
read -r -d '' INV <<'BODY'
inv() {
  local r="$1" label="$2" up
  echo; echo "### ${label}: ${r}"
  [ -e "${r}/.git" ] || { echo "  [MISSING] not a git working tree"; return; }
  cd "${r}" || return
  G="git --no-optional-locks"
  echo "  root      : $($G rev-parse --show-toplevel)"
  echo "  remote    : $($G remote get-url origin 2>/dev/null || echo none)"
  echo "  branch    : $($G rev-parse --abbrev-ref HEAD)"
  echo "  HEAD      : $($G log -1 --format='%h  %cd  %s' --date=format:'%Y-%m-%d %H:%M')"
  up=$($G rev-parse --abbrev-ref '@{u}' 2>/dev/null)
  echo "  upstream  : ${up:-none}"
  [ -n "${up}" ] && echo "  vs upstream (as last fetched): $($G rev-list --left-right --count HEAD...'@{u}' | awk '{print "ahead "$1", behind "$2}')"
  echo "  staged    : $($G diff --cached --name-only | wc -l | tr -d ' ')   unstaged: $($G diff --name-only | wc -l | tr -d ' ')   untracked: $($G ls-files --others --exclude-standard | wc -l | tr -d ' ')"
  echo "  stashes   : $($G stash list | wc -l | tr -d ' ')   worktrees: $($G worktree list | wc -l | tr -d ' ')"
  echo "  local commits not on upstream:"; [ -n "${up}" ] && $G log --oneline '@{u}..HEAD' | sed 's/^/    /' | head -20
  echo "  tracked changes (XY path fingerprint):"
  $G status --porcelain | grep -v '^??' | while IFS= read -r l; do
    p="${l:3}"; p="${p#* -> }"
    if [ -e "$p" ]; then h=$(git hash-object "$p" | cut -c1-10); else h=deleted; fi
    printf '    %s %s %s\n' "${l:0:2}" "$p" "$h"; echo "MANIFEST|${label}|${l:0:2}|${p}|${h}" >> "${MAN}"
  done
  echo "  untracked (folders collapsed, first 60):"
  $G ls-files --others --exclude-standard --directory | grep -v '^logs/' | head -60 | sed 's/^/    ?? /'
  $G ls-files --others --exclude-standard | grep -v '^logs/' | while IFS= read -r p; do echo "MANIFEST|${label}|??|${p}|$(git hash-object "$p" 2>/dev/null | cut -c1-10)" >> "${MAN}"; done
}
BODY

run_here() {   # $1 = label prefix; then pairs: path label
  local pre="$1"; shift; MAN="${OUT}/manifest-${pre}.txt"; : > "${MAN}"
  ( eval "${INV}"; while [ $# -gt 1 ]; do inv "$1" "$2"; shift 2; done )
}

hdr "0. GitHub branch heads (git ls-remote from the Mac, read-only)"
for r in "${HOME}/runshore-v2" "${HOME}/runshore-v2-containerd"; do
  [ -d "$r/.git" ] || continue
  u=$(git -C "$r" remote get-url origin 2>/dev/null); echo "  ${u}"
  if o=$(timeout 30 git -C "$r" ls-remote --heads origin 2>&1); then echo "$o" | awk '{printf "    %s  %s\n", substr($1,1,7), $2}' | sed 's#refs/heads/##' | head -15
  else echo "    [could not reach GitHub] $(echo "$o" | tr '\n' ' ' | cut -c1-160)"; fi
done

hdr "1. Mac"
export OUT; MAN="${OUT}/manifest-mac.txt"; : > "${MAN}"
( eval "${INV}"; inv "${HOME}/runshore-v2" "mac-docker"; inv "${HOME}/runshore-v2-containerd" "mac-containerd" )

hdr "2. Lima (${VM})"
if [ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ]; then
  limactl shell ${VM} -- bash -s -- "${INV}" <<'LIMA' > "${OUT}/lima.raw" 2>&1
set -u; eval "$1"; MAN=/tmp/rs-inv-man.txt; : > "$MAN"
echo "  host: $(hostname)  user: $(id -un)"
inv "$HOME/runshore-v2-containerd" "lima-containerd"
for d in "$HOME"/runshore-v2 "$HOME"/*/runshore-v2; do [ -e "$d/.git" ] && inv "$d" "lima-docker?"; done
echo "----MANIFEST----"; cat "$MAN"; rm -f "$MAN"
LIMA
  sed '/^----MANIFEST----$/,$d' "${OUT}/lima.raw"; sed -n '/^----MANIFEST----$/,$p' "${OUT}/lima.raw" | grep '^MANIFEST' > "${OUT}/manifest-lima.txt"
else echo "  [SKIP] Lima VM ${VM} is not running"; fi

hdr "3. Windows laptop (${WIN})"
B=$(printf '%s\n' "${INV}" | base64 | tr -d '\n')
WINBODY=$(cat <<'WINB'
set -u; eval "$(echo "$INVB64" | base64 -d)"; MAN=/tmp/rs-inv-man.txt; : > "$MAN"
echo "  WSL distro: $WSL_DISTRO_NAME  user: $(id -un)  host: $(hostname)"
echo "  git working trees found (WSL /root /home, depth 4; C:\\Users, depth 4, 90 s limit), remote containing 'runshore':"
L=$( { find /root /home -maxdepth 4 -name .git 2>/dev/null; timeout 90 find /mnt/c/Users -maxdepth 4 -name .git 2>/dev/null; } | sed 's#/\.git$##' | sort -u)
F=""; for d in $L; do u=$(git -C "$d" remote get-url origin 2>/dev/null); case "$u" in *runshore*) echo "    $d  ($u)"; F="$F $d";; esac; done
[ -n "$F" ] || echo "    none"
for d in $F; do u=$(git -C "$d" remote get-url origin 2>/dev/null)
  case "$u" in *runshore-v2-containerd*) lab=win-containerd;; *runshore-v2*) lab=win-docker;; *) lab="win-other";; esac
  inv "$d" "$lab"; done
echo "----MANIFEST----"; cat "$MAN"; rm -f "$MAN"
WINB
)
WB=$(printf 'INVB64=%s\n%s\n' "${B}" "${WINBODY}" | base64 | tr -d '\n')
echo "+ ssh ${WIN} wsl.exe --list --verbose"
timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe --list --verbose" 2>&1 | perl -ne '$|=1; s/[\r\0]//g; print "    $_" unless /post-quantum|store now, decrypt|may need to be upgraded|^\s*$/'
echo "+ ssh ${WIN} wsl.exe -d ${DISTRO} --user ${WUSER}: search and inventory (read-only)"
timeout 240 ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
  "wsl.exe -d ${DISTRO} --user ${WUSER} --exec /bin/bash -c \"echo ${WB} | base64 -d | bash -s\"" 2>&1 \
  | perl -ne '$|=1; s/[\r\0]//g; print unless /post-quantum|store now, decrypt|may need to be upgraded/' > "${OUT}/windows.raw"
echo "  (exit ${PIPESTATUS[0]})"
sed '/^----MANIFEST----$/,$d' "${OUT}/windows.raw"; sed -n '/^----MANIFEST----$/,$p' "${OUT}/windows.raw" | grep '^MANIFEST' > "${OUT}/manifest-windows.txt"

hdr "4. Same path changed in more than one place (same fingerprint = identical content)"
cat "${OUT}"/manifest-*.txt 2>/dev/null | awk -F'|' '{k=$4; seen[k]=seen[k] sprintf("  %s:%s:%s", $2,$3,$5); n[k]++} END {for (k in n) if (n[k]>1) print k "  ->" seen[k]}' | sort | head -120

hdr "DONE (read-only; nothing changed)"
echo "Report: ${OUT}/inventory.txt   manifests: ${OUT}/manifest-*.txt"
command -v pbcopy >/dev/null && pbcopy < "${OUT}/inventory.txt" && echo "(copied to clipboard)"
