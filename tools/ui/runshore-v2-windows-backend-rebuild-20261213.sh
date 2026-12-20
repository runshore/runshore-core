#!/usr/bin/env bash
# runshore-v2-windows-backend-rebuild-20261213.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop WSL (ssh runshore-laptop) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-windows-backend-rebuild-20261213.sh
#
# WHY : 13 Dec: Windows fast-forwarded to 362b0ab, which adds a Go route (customer databases: Change password).
#       Windows still runs the old backend binary. Same steps as step 5 of runshore-v2-commit-sync-20261212.sh.
# WHAT: 1. Checks Windows' repo is on the Mac's commit (read-only).
#       2. Asks, then in WSL RunShore-Ubuntu-24.04: go build to a new file, keeps the old binary as .bak-<time>,
#          swaps it in, systemctl restart runshore-stack, waits for :8080 and :5173. A failed build changes nothing.
#          RunShore on Windows is away for about 30 seconds. The customer distro is not touched.
set -u
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
MAC_REPO="${HOME}/runshore-v2-containerd"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"; LOG="${MAC_REPO}/logs/ui/windows-backend-rebuild-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
[ -f "${MAC_REPO}/local/machines.env" ] && . "${MAC_REPO}/local/machines.env"
WUSER="${RS_WIN_USER:-root}"; WREPO="${RS_WIN_REPO:-/root/runshore-v2-containerd}"
winrun() {  # the script travels base64-encoded (same pattern as the other sync scripts)
  local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
    "wsl.exe -d ${DISTRO} --user ${WUSER} --exec /bin/bash -c \"echo ${b} | base64 -d | bash -s\"" 2>&1 \
    | perl -ne '$|=1; s/[\r\0]//g; print unless /post-quantum|store now, decrypt|may need to be upgraded/'   # line by line, so progress shows live
  return ${PIPESTATUS[0]}
}

step "1. Windows repo (read-only)"
MAC_HEAD=$(git -C "${MAC_REPO}" rev-parse --short HEAD)
echo "+ ssh ${WIN} wsl -d ${DISTRO}: git log -1"
WIN_HEAD=$(winrun "git -C '${WREPO}' rev-parse --short HEAD") || { echo "[FAIL] cannot reach Windows WSL. Nothing changed."; finish 1; }
WIN_HEAD=$(echo "${WIN_HEAD}" | tail -1)
echo "  Mac     : ${MAC_HEAD}"; echo "  Windows : ${WIN_HEAD}"
[ "${WIN_HEAD}" = "${MAC_HEAD}" ] || { echo "[FAIL] Windows is not on the Mac's commit; run the sync first. Nothing changed."; finish 1; }

step "2. Rebuild RunShore's backend on Windows and restart it"
echo "In WSL ${DISTRO} (${WREPO}/ui/backend): go build, keep the old binary as .bak-${TS}, systemctl restart runshore-stack."
echo "RunShore on Windows is away for about 30 seconds. The customer distro is not touched."
read -r -p "Rebuild and restart Windows' RunShore now? (Type y and Enter. Do not paste other commands while this waits.) " A
[ "${A}" = y ] || { echo "Skipped. Nothing changed."; finish 0; }
winrun "set -u; export PATH=\"\$PATH:/usr/local/go/bin:\$HOME/go/bin\"; cd '${WREPO}/ui/backend' || exit 1
echo '+ git log -1 --oneline'; git -C '${WREPO}' log -1 --oneline
command -v go >/dev/null || { echo '  [FAIL] go not found: nothing changed'; exit 1; }
rm -f database-assessment-platform.new; echo '+ go build -o database-assessment-platform.new .'; timeout 600 go build -o database-assessment-platform.new . 2>&1 | tail -10 || true
[ -s database-assessment-platform.new ] || { echo '  [FAIL] build failed: running binary unchanged'; exit 1; }
[ -f database-assessment-platform ] && cp -p database-assessment-platform database-assessment-platform.bak-${TS} && echo '+ kept database-assessment-platform.bak-${TS}'
mv database-assessment-platform.new database-assessment-platform
S=; [ \"\$(id -u)\" = 0 ] || S='sudo -n'; echo \"+ \$S systemctl restart runshore-stack\"; \$S systemctl restart runshore-stack 2>&1 || exit 1
for i in \$(seq 1 30); do b=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:8080/); u=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:5173/); [ \"\$u\" = 200 ] && [ \"\$b\" != 000 ] && break; sleep 2; done
echo \"  backend :8080 -> HTTP \$b   UI :5173 -> HTTP \$u\"; [ \"\$u\" = 200 ] && [ \"\$b\" != 000 ]"
RC=$?

step "RESULT"
[ ${RC} -eq 0 ] && echo "  PASS: Windows' RunShore runs ${MAC_HEAD}'s backend (old binary kept as .bak-${TS})." \
               || echo "  FAIL: see above. If the build failed, the old binary is still running."
finish ${RC}
