#!/usr/bin/env bash
# tools/tests/sap_media_test.sh -- tests for scripts/install/sap_media.sh
# Run on the Mac (bash 3.2, bsdtar) and in Linux/WSL (GNU tar). Uses small fixed archives in
# tools/tests/fixtures/sap_media (no SAP software in them) and temporary folders only.
#   bash tools/tests/sap_media_test.sh [REAL_ARCHIVE]
# REAL_ARCHIVE (optional): the customer's real ASE_Suite.linuxamd64.tgz -- must validate.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SM="$REPO/scripts/install/sap_media.sh"
FX="$HERE/fixtures/sap_media"
P=0; F=0
ok()   { echo "  PASS  $*"; P=$((P+1)); }
bad()  { echo "  FAIL  $*"; F=$((F+1)); }
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT

echo "== environment: $(uname -s), bash ${BASH_VERSION}, $(tar --version 2>/dev/null | head -n 1)"

echo "== validate: expected result code per archive"
expect() { # fixture expected-code
    local rc out
    out="$(bash "$SM" validate "$FX/$1" 2>"$T/err")"; rc=$?
    if [ "$rc" = "$2" ]; then
        if [ "$2" = 0 ]; then printf '%s\n' "$out" | grep -q '^sha256=[0-9a-f]\{64\}$' && ok "$1 -> 0 (sha256 printed)" || bad "$1 -> 0 but no sha256"
        else grep -q "^\[RS-SAP-00$2\]" "$T/err" && grep -q 'See docs/customer/TROUBLESHOOTING.md' "$T/err" && ok "$1 -> RS-SAP-00$2 with action and help link" || bad "$1 -> rc $rc but message not as expected: $(head -n 1 "$T/err")"; fi
    else bad "$1 -> rc $rc, expected $2: $(grep '^\[' "$T/err" | head -n 1)"; fi
}
expect good.tgz 0
expect good-dotslash.tgz 0
expect other-version.tgz 0
expect abs-path.tgz 3
expect dotdot-path.tgz 3
expect link-abs.tgz 4
expect link-escape.tgz 4
expect hardlink-escape.tgz 4
expect no-setup.tgz 5
expect wrapped.tgz 5
expect not-an-archive.tgz 2
expect truncated.tgz 2
expect does-not-exist.tgz 1
cp "$FX/good.tgz" "$T/unreadable.tgz"; chmod 000 "$T/unreadable.tgz"
if [ "$(id -u)" != 0 ]; then
    bash "$SM" validate "$T/unreadable.tgz" >/dev/null 2>&1; rc=$?
    [ $rc = 1 ] && ok "unreadable file -> RS-SAP-001" || bad "unreadable file -> rc $rc, expected 1"
else echo "  skip  unreadable-file test (running as root)"; fi
chmod 600 "$T/unreadable.tgz"
a="$(bash "$SM" validate "$FX/good.tgz" 2>/dev/null)"; b="$(bash "$SM" validate "$FX/other-version.tgz" 2>/dev/null)"
[ "$a" != "$b" ] && ok "two different installer versions both accepted (no fixed checksum)" || bad "version check"

echo "== resolve: one rule for where the installer is"
R="$T/repo"; mkdir -p "$R/shared/secrets/runtime" "$R/software/sybase/media"
res() { SYBASE_ASE_MEDIA="${ENVSET:-}" bash "$SM" resolve "$R" 2>"$T/rerr"; }
out="$(res)"; rc=$?
[ $rc = 0 ] && echo "$out" | grep -qx 'source=default' && echo "$out" | grep -qx 'status=missing' && ok "no setting, no file -> default folder, missing" || bad "resolve default/missing: rc $rc $out"
cp "$FX/good.tgz" "$R/software/sybase/media/ASE_Suite.linuxamd64.tgz"
out="$(res)"; echo "$out" | grep -qx 'status=found' && echo "$out" | grep -qx "archive=$R/software/sybase/media/ASE_Suite.linuxamd64.tgz" && ok "no setting, file in default folder -> found" || bad "resolve default/found: $out"
mkdir -p "$T/media2"; cp "$FX/good.tgz" "$T/media2/ASE_Suite.linuxamd64.tgz"
echo "SYBASE_ASE_MEDIA=$T/media2" > "$R/shared/secrets/runtime/secrets.env"
out="$(res)"; echo "$out" | grep -qx 'source=setting' && echo "$out" | grep -qx "folder=$T/media2" && echo "$out" | grep -qx 'status=found' && ok "setting = folder -> that folder, found (setting wins over default)" || bad "resolve setting folder: $out"
echo "SYBASE_ASE_MEDIA=\"$T/media2/ASE_Suite.linuxamd64.tgz\"" > "$R/shared/secrets/runtime/secrets.env"
out="$(res)"; echo "$out" | grep -qx "archive=$T/media2/ASE_Suite.linuxamd64.tgz" && echo "$out" | grep -qx "folder=$T/media2" && ok "setting = file (quoted) -> its folder and file" || bad "resolve setting file: $out"
echo "SYBASE_ASE_MEDIA=$T/nowhere" > "$R/shared/secrets/runtime/secrets.env"
out="$(res)"; rc=$?
[ $rc = 8 ] && grep -q '^\[RS-SAP-008\]' "$T/rerr" && echo "$out" | grep -qx 'status=missing' && ok "setting points nowhere -> RS-SAP-008, not silently the default" || bad "resolve setting missing: rc $rc $out"
out="$(ENVSET="$T/media2" res)"; echo "$out" | grep -qx "folder=$T/media2" && ok "SYBASE_ASE_MEDIA in the environment overrides secrets.env" || bad "env override: $out"
mkdir -p "$T/home/sap"; cp "$FX/good.tgz" "$T/home/sap/ASE_Suite.linuxamd64.tgz"
echo "SYBASE_ASE_MEDIA=~/sap" > "$R/shared/secrets/runtime/secrets.env"
out="$(HOME="$T/home" res)"; echo "$out" | grep -qx "folder=$T/home/sap" && echo "$out" | grep -qx 'status=found' && ok "setting with ~/ -> home folder" || bad "resolve ~/: $out"

echo "== stage: copy into software/sybase/media and verify"
S="$T/stage-repo"; mkdir -p "$S"
cp "$FX/good.tgz" "$T/Downloads-ASE.tgz"
out="$(bash "$SM" stage "$T/Downloads-ASE.tgz" "$S" 2>"$T/serr")"; rc=$?
want="$(bash "$SM" validate "$FX/good.tgz" 2>/dev/null | sed -n 's/^sha256=//p')"
[ $rc = 0 ] && [ -f "$S/software/sybase/media/ASE_Suite.linuxamd64.tgz" ] && echo "$out" | grep -qx "sha256=$want" && ok "stage copies under the canonical name and verifies sha256" || bad "stage: rc $rc $out $(cat "$T/serr")"
out="$(bash "$SM" stage "$T/Downloads-ASE.tgz" "$S" 2>"$T/serr")"; rc=$?
[ $rc = 0 ] && grep -q 'already staged' "$T/serr" && ok "stage again -> already staged, no second copy" || bad "stage twice: rc $rc"
ls "$S/software/sybase/media/" | grep -q partial && bad "a .partial file was left behind" || ok "no .partial file left behind"
S2="$T/stage-bad"; mkdir -p "$S2"
bash "$SM" stage "$FX/abs-path.tgz" "$S2" >/dev/null 2>"$T/serr"; rc=$?
[ $rc = 3 ] && [ ! -e "$S2/software/sybase/media/ASE_Suite.linuxamd64.tgz" ] && ok "unsafe archive is refused and nothing is staged" || bad "stage unsafe: rc $rc"
bash "$SM" validate "$FX/abs-path.tgz" >/dev/null 2>&1; [ ! -e /etc/cron.d/evil ] && [ ! -e "$FX/../outside.txt" ] && ok "validation never unpacks anything" || bad "something was unpacked"

if [ -n "${1:-}" ]; then
    echo "== the real SAP ASE archive: $1"
    out="$(bash "$SM" validate "$1")"; rc=$?
    [ $rc = 0 ] && ok "real archive validates ($(printf '%s\n' "$out" | sed -n 's/^sha256=//p'))" || bad "real archive -> rc $rc"
fi

echo "== $P passed, $F failed"
[ $F = 0 ]
