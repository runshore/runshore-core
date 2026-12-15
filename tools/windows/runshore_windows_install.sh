#!/usr/bin/env bash
###############################################################################
# tools/windows/runshore_windows_install.sh -- install RunShore (containerd edition) on the Windows laptop
# from the Mac, over SSH (as the WSL2 rebuild v2.0.8 did). Run on: the Mac.
#   bash tools/windows/runshore_windows_install.sh --audit                 read-only checks (default)
#   bash tools/windows/runshore_windows_install.sh --install [--sap FILE] [--rebuild]
# --audit   : SSH reaches the laptop; WSL list; free space; stages the Windows scripts and checks they
#             parse in Windows PowerShell. Changes nothing on WSL.
# --install : git bundle of work/containerd-runtime from this Mac repo (committed code only), copied
#             to %USERPROFILE%\RunShore-Install with sha256 checked on Windows, then runs
#             scripts/install/windows/install_runshore_windows.ps1 there, interactively.
#   --sap FILE  also copies your SAP ASE installer (your own licensed media, your own PC) and
#               answers setup's SAP question with it. Without it, setup asks (Enter skips Sybase).
#   --rebuild   the worker exports the existing RunShore distro and removes it only after you type
#               REBUILD; without it, an existing distro and clone are kept and updated.
# WINDOWS_SSH_ALIAS (default runshore-laptop) is the Mac's SSH alias for Windows OpenSSH.
# Log: logs/windows/install-<time>.log in this repo (also copied to the clipboard).
###############################################################################
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ALIAS="${WINDOWS_SSH_ALIAS:-runshore-laptop}"
BRANCH="${RUNSHORE_BRANCH:-work/containerd-runtime}"
MODE=audit; SAP=""; REBUILD=""
while [ $# -gt 0 ]; do case "$1" in
    --audit) MODE=audit ;; --install) MODE=install ;; --rebuild) REBUILD=1 ;;
    --sap) SAP="${2:-}"; shift ;; *) echo "unknown option: $1"; exit 64 ;; esac; shift; done
TS="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$REPO/logs/windows"; LOG="$REPO/logs/windows/$MODE-$TS.log"
exec > >(tee "$LOG") 2>&1
hdr() { printf '\n=================== %s ===================\n' "$*"; }
show() { printf '+ %s\n' "$*"; }
finish() { echo; echo "Log: $LOG"; command -v pbcopy >/dev/null && { pbcopy < "$LOG"; echo "Output copied to the clipboard. Paste it back."; }; }
die() { echo; echo "STOP: $*"; finish; exit 1; }
# Windows' older OpenSSH makes the Mac client print a "post-quantum key exchange" warning: harmless, filtered.
quiet() { grep -v -e '^\*\* ' >&2; }
KA="-o ServerAliveInterval=30 -o ServerAliveCountMax=20"   # keep the link up while a prompt waits
W() { ssh -o BatchMode=yes -o ConnectTimeout=15 $KA "$ALIAS" "$@" 2> >(quiet); }
PS() { W "powershell.exe -NoLogo -NoProfile -Command \"$1\""; }
DEST='RunShore-Install'    # under %USERPROFILE% on Windows
FILES="scripts/install/versions.env scripts/install/windows/prepare_windows_host.ps1 scripts/install/windows/install_runshore_windows.ps1"

hdr "0. This Mac and the laptop ($MODE)"
cd "$REPO" || exit 1
for c in ssh scp git shasum; do command -v $c >/dev/null || die "$c is missing on the Mac"; done
echo "  repo: $REPO   branch: $BRANCH   commit: $(git rev-parse --short "$BRANCH" 2>/dev/null || echo '?')"
git rev-parse --verify -q "$BRANCH" >/dev/null || die "branch $BRANCH not found in $REPO"
for f in $FILES; do [ -f "$f" ] || die "$f is missing in $REPO"
    git diff --quiet "$BRANCH" -- "$f" 2>/dev/null && git cat-file -e "$BRANCH:$f" 2>/dev/null || echo "  note: $f is not committed as-is on $BRANCH -- the working-tree copy is used (trial)"; done
show "ssh $ALIAS whoami"
WHO="$(W whoami 2>&1)" || die "cannot reach the laptop over SSH as '$ALIAS' ($WHO). Wake the laptop, check Windows OpenSSH Server is running, or set WINDOWS_SSH_ALIAS."
echo "  laptop user: $WHO"
show "ssh $ALIAS wsl.exe --list --verbose"
W "wsl.exe --list --verbose" 2>&1 | tr -d '\000' | sed 's/^/  /'
show "free space on C:"
PS "[math]::Round((Get-PSDrive C).Free/1GB,1)" | tr -d '\r' | sed 's/^/  GiB free: /'

hdr "1. Stage the Windows scripts (working tree) and parse them"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
for f in $FILES; do mkdir -p "$T/stage/$(dirname "$f")"; cp "$f" "$T/stage/$f"; done
show "ssh: mkdir %USERPROFILE%\\$DEST ; scp -r scripts"
W "cmd.exe /c \"if not exist $DEST mkdir $DEST\"" >/dev/null
scp -q -r "$T/stage/scripts" "$ALIAS:$DEST/" 2> >(quiet) || die "copying the scripts to the laptop failed"
for f in prepare_windows_host.ps1 install_runshore_windows.ps1; do
    show "Windows PowerShell parser: $f"
    PS "\$p=Join-Path \$env:USERPROFILE '$DEST\\scripts\\install\\windows\\$f'; \$t=\$null; \$e=\$null; \$null=[System.Management.Automation.Language.Parser]::ParseFile(\$p,[ref]\$t,[ref]\$e); if(\$e.Count -gt 0){\$e | Format-List; exit 1}; 'PowerShell syntax: PASS'" \
        | tr -d '\r' | sed 's/^/  /'; [ "${PIPESTATUS[0]}" = 0 ] || die "$f does not parse in Windows PowerShell"
done
if [ "$MODE" = audit ]; then
    hdr "RESULT"; echo "  AUDIT: PASS -- nothing was changed on WSL. Next: --install [--sap FILE] [--rebuild]"; finish; exit 0
fi

hdr "2. Code bundle ($BRANCH) and checksums"
BUNDLE="$T/runshore-containerd.bundle"
show "git bundle create runshore-containerd.bundle $BRANCH"
git bundle create -q "$BUNDLE" "$BRANCH" || die "bundle failed"
git bundle verify -q "$BUNDLE" >/dev/null 2>&1 || die "bundle does not verify"
BSHA="$(shasum -a 256 "$BUNDLE" | cut -c1-64)"; echo "  bundle: $(( $(wc -c < "$BUNDLE") / 1048576 )) MiB  sha256 $BSHA"
show "scp runshore-containerd.bundle -> %USERPROFILE%\\$DEST"
scp -q "$BUNDLE" "$ALIAS:$DEST/" 2> >(quiet) || die "copying the bundle failed"
WSHA="$(PS "(Get-FileHash (Join-Path \$env:USERPROFILE '$DEST\\runshore-containerd.bundle') -Algorithm SHA256).Hash.ToLower()" | tr -d '\r\n ')"
[ "$WSHA" = "$BSHA" ] && echo "  PASS  bundle sha256 matches on Windows" || die "bundle sha256 on Windows ($WSHA) differs from the Mac's"
SAPARG=""
if [ -n "$SAP" ]; then
    [ -f "$SAP" ] || die "SAP installer not found: $SAP"
    show "bash scripts/install/sap_media.sh validate $SAP   (on the Mac first: nothing unpacked)"
    SSHA="$(bash scripts/install/sap_media.sh validate "$SAP" | sed -n 's/^sha256=//p')"; [ -n "$SSHA" ] || die "the SAP installer did not pass the checks (above)"
    if [ "$(PS "if(Test-Path (Join-Path \$env:USERPROFILE '$DEST\\ASE_Suite.linuxamd64.tgz')){(Get-FileHash (Join-Path \$env:USERPROFILE '$DEST\\ASE_Suite.linuxamd64.tgz') -Algorithm SHA256).Hash.ToLower()}" | tr -d '\r\n ')" = "$SSHA" ]; then
        echo "  the laptop already has this SAP installer (same sha256)"
    else
        show "scp <SAP installer> -> %USERPROFILE%\\$DEST\\ASE_Suite.linuxamd64.tgz  ($(( $(wc -c < "$SAP") / 1048576 )) MiB)"
        scp -q "$SAP" "$ALIAS:$DEST/ASE_Suite.linuxamd64.tgz" 2> >(quiet) || die "copying the SAP installer failed"
        WS="$(PS "(Get-FileHash (Join-Path \$env:USERPROFILE '$DEST\\ASE_Suite.linuxamd64.tgz') -Algorithm SHA256).Hash.ToLower()" | tr -d '\r\n ')"
        [ "$WS" = "$SSHA" ] && echo "  PASS  SAP installer sha256 matches on Windows" || die "SAP installer sha256 on Windows differs (RS-SAP-007)"
    fi
    SAPARG=" -SapInstaller \"%USERPROFILE%\\$DEST\\ASE_Suite.linuxamd64.tgz\""
fi

hdr "3. Run the installer on the laptop (interactive)"
CMD="powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File \"%USERPROFILE%\\$DEST\\scripts\\install\\windows\\install_runshore_windows.ps1\" -Bundle \"%USERPROFILE%\\$DEST\\runshore-containerd.bundle\" -Branch $BRANCH$SAPARG${REBUILD:+ -Rebuild}"
show "ssh -tt $KA $ALIAS $CMD"
ssh -tt $KA "$ALIAS" "$CMD" 2> >(quiet); RC=$?
hdr "RESULT"
case $RC in
  0) echo "  WINDOWS INSTALL: PASS -- open http://localhost:5173/ on the laptop" ;;
  3) echo "  WINDOWS INSTALL: PAUSED -- create the Linux user / restart Windows as shown above, then run --install again" ;;
  *) echo "  WINDOWS INSTALL: STOPPED (code $RC) -- see above; the laptop log is %USERPROFILE%\\RunShore\\logs" ;;
esac
finish; exit $RC
