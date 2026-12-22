#!/usr/bin/env bash
# tools/tests/sap_media_offer_test.sh (runshore-sap-media-v1) -- scripts/install/sap_media_offer.sh, both ways:
#   lima:VM  (macOS) with a stand-in limactl: the "VM" is a temporary folder, so nothing real is touched
#   local    (Linux / WSL 2) into a temporary repo
# Mac or Linux.   bash tools/tests/sap_media_offer_test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
FX="$HERE/fixtures/sap_media"
MSM="$REPO/scripts/install/sap_media_offer.sh"
P=0; F=0
ok()  { echo "  PASS  $*"; P=$((P+1)); }
bad() { echo "  FAIL  $*"; F=$((F+1)); }
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin" "$T/mac" "$T/vmhome"
GR="$T/vmhome/runshore"; mkdir -p "$GR/shared/secrets/runtime"
cat > "$T/bin/limactl" <<'STUB'
#!/bin/bash
# stand-in: copy SRC VM:DEST | shell VM bash -lc CMD
case "$1" in
  copy) [ -n "${STUB_COPY_FAIL:-}" ] && case "$3" in *.incoming*) exit 1;; esac
        dest="${3#*:}"
        if [ -n "${STUB_SWAP:-}" ] && case "$dest" in *.incoming*) true;; *) false;; esac; then cp "$STUB_SWAP" "$dest"; else cp "$2" "$dest"; fi ;;
  shell) shift 2; [ "$1" = bash ] && shift; shift; HOME="$STUB_VMHOME" bash -c "$1" ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$T/bin/limactl"
SHA() { (shasum -a 256 "$1" 2>/dev/null || sha256sum "$1") | cut -c1-64; }
STAGED="$GR/software/sybase/media/ASE_Suite.linuxamd64.tgz"
run() { # env assignments..., then the script; stdin closed (unattended)
    env PATH="$T/bin:$PATH" STUB_VMHOME="$T/vmhome" RUNSHORE_SAP_SUGGEST="$T/mac/none.tgz" "$@" \
        bash "$MSM" "$TGT" "$GR" </dev/null > "$T/out" 2>&1
}
has() { grep -q -- "$1" "$T/out"; }
cp "$FX/good.tgz" "$T/mac/My ASE Suite.tgz"; cp "$FX/other-version.tgz" "$T/mac/ase-other.tgz"
cp "$FX/link-escape.tgz" "$T/mac/unsafe.tgz"

suite() { # TGT
TGT="$1"; echo; echo "######## $TGT"
rm -rf "$GR/software" "$GR/shared/secrets/runtime/"*
echo "== unattended (RUNSHORE_SAP_ASE_INSTALLER)"
run RUNSHORE_SAP_ASE_INSTALLER=""; rc=$?
[ $rc = 0 ] && has 'Sybase skipped' && [ ! -e "$STAGED" ] && ok "empty -> Sybase skipped, nothing staged, setup continues (rc 0)" || bad "empty: rc $rc"
has 'does not download, bundle or redistribute' && has 'validate the archive and securely stage it' && ok "the wizard text is shown (setup/messages/sap_ase.txt)" || bad "wizard text"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/missing.tgz"; rc=$?
[ $rc = 0 ] && has 'RS-SAP-001' && has 'Continuing without Sybase' && [ ! -e "$STAGED" ] && ok "missing file -> RS-SAP-001, setup continues without Sybase" || bad "missing: rc $rc"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/unsafe.tgz"; rc=$?
[ $rc = 0 ] && has 'RS-SAP-004' && [ ! -e "$GR/software/sybase/media/.incoming" ] && [ ! -e "$STAGED" ] && ok "unsafe archive -> RS-SAP-004 on the Mac, nothing copied into the VM" || bad "unsafe: rc $rc"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/My ASE Suite.tgz"; rc=$?
[ $rc = 0 ] && [ "$(SHA "$STAGED" 2>/dev/null)" = "$(SHA "$T/mac/My ASE Suite.tgz")" ] && has 'sha256 matches' && ok "valid file (spaces in its name) -> staged in the VM as ASE_Suite.linuxamd64.tgz, checksums match" || bad "valid: rc $rc $(tail -n 3 "$T/out")"
[ ! -e "$GR/software/sybase/media/.incoming" ] && [ ! -e /tmp/runshore-sap_media.sh.unused ] && ok "temporary copy in the VM removed" || bad ".incoming left behind"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/My ASE Suite.tgz"
has 'already has this exact installer' && ok "same file again -> nothing copied" || bad "same again: $(tail -n 2 "$T/out")"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/ase-other.tgz"
[ "$(SHA "$STAGED")" = "$(SHA "$T/mac/ase-other.tgz")" ] && ok "another ASE release -> replaces the staged one (no fixed checksum)" || bad "other release"
run RUNSHORE_SAP_ASE_INSTALLER=""
has 'Keeping the installer already staged' && [ -f "$STAGED" ] && ok "empty answer with one already staged -> kept" || bad "keep staged"

if [ "$TGT" != local ]; then
echo "== transfer problems"
rm -f "$STAGED"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/My ASE Suite.tgz" STUB_SWAP="$FX/other-version.tgz"; rc=$?
[ $rc = 0 ] && has 'RS-SAP-007' && [ ! -e "$STAGED" ] && ok "VM copy differs from the Mac file -> RS-SAP-007, removed" || bad "mismatch: rc $rc $(grep RS- "$T/out")"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/My ASE Suite.tgz" STUB_COPY_FAIL=1; rc=$?
[ $rc = 0 ] && has 'RS-SAP-006' && [ ! -e "$STAGED" ] && ok "copy into the VM fails -> RS-SAP-006, setup continues" || bad "copy fail: rc $rc"
fi

echo "== an existing SAP ASE Installer Folder setting"
rm -f "$STAGED"
SE="$GR/shared/secrets/runtime/secrets.env"
mkdir -p "$T/vmhome/sap"; cp "$FX/good.tgz" "$T/vmhome/sap/ASE_Suite.linuxamd64.tgz"
printf 'OTHER_SECRET=keep-me-123\nSYBASE_ASE_MEDIA=%s\n' "$T/vmhome/sap" > "$SE"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/ase-other.tgz"
has 'points to a valid installer' && has 'Nothing to stage' && [ ! -e "$STAGED" ] && ok "setting points to a valid installer -> used, nothing staged, said on screen" || bad "valid setting: $(tail -n 3 "$T/out")"
printf 'OTHER_SECRET=keep-me-123\nSYBASE_ASE_MEDIA=%s\nLAST=1\n' "$T/vmhome/gone" > "$SE"
run RUNSHORE_SAP_ASE_INSTALLER="$T/mac/My ASE Suite.tgz"
grep -qx "SYBASE_ASE_MEDIA=$GR/software/sybase/media" "$SE" && grep -qx 'OTHER_SECRET=keep-me-123' "$SE" && grep -qx 'LAST=1' "$SE" && [ -f "$STAGED" ] \
    && has 'RS-SAP-008' && has 'setting changed to' && ok "setting points nowhere + new file -> staged, setting replaced (said on screen), other lines kept" || bad "bad setting: $(grep -c . "$SE") lines"
ls "$GR/shared/secrets/runtime/" | grep -q 'secrets.env.bak-' && ok "secrets.env backed up before the change" || bad "no backup"
has 'keep-me-123' && bad "a setting value was printed" || ok "no setting values printed"
: > "$SE"; rm -f "$STAGED"

echo "== interactive (a terminal answers)"
term() { # answers... : typed answers (RUNSHORE_SAP_TEST_TTY=1: asked as on a terminal)
    printf '%s\n' "$@" | env PATH="$T/bin:$PATH" STUB_VMHOME="$T/vmhome" RUNSHORE_SAP_SUGGEST="$T/mac/My ASE Suite.tgz" \
        RUNSHORE_SAP_TEST_TTY=1 bash "$MSM" "$TGT" "$GR" > "$T/out" 2>&1
}
term ""
has 'or Enter to skip' && has 'Sybase skipped' && [ ! -e "$STAGED" ] && ok "Enter -> skipped" || bad "interactive skip: $(tail -n 2 "$T/out")"
term "$T/mac/unsafe.tgz" "'$T/mac/My ASE Suite.tgz'"
has 'RS-SAP-004' && has 'Give another path' && [ -f "$STAGED" ] && ok "unsafe file, then a quoted path -> asked again, then staged" || bad "interactive retry: $(tail -n 3 "$T/out")"
rm -f "$STAGED"
term "$(printf '%s' "$T/mac/My ASE Suite.tgz" | sed 's/ /\\ /g')"
[ -f "$STAGED" ] && ok "a dragged-in path (spaces as '\\ ') -> staged" || bad "dragged path: $(tail -n 3 "$T/out")"
rm -f "$STAGED"
term d
has 'type d and Enter to use it' && [ -f "$STAGED" ] && ok "suggested file shown; d uses it" || bad "suggestion: $(tail -n 3 "$T/out")"
rm -f "$STAGED"
term /nope1 /nope2 /nope3
has 'Three tries' && [ ! -e "$STAGED" ] && ok "three unusable answers -> stops asking, continues without Sybase" || bad "three tries"

}
suite lima:runshore-linux
suite local

echo; echo "######## paths as typed (WSL and Mac)"
n() { bash "$MSM" --norm "$1"; }
[ "$(n 'C:\Users\Example User\Downloads\ASE_Suite.linuxamd64.tgz')" = "/mnt/c/Users/Example User/Downloads/ASE_Suite.linuxamd64.tgz" ] && ok "WSL: C:\\Users\\...\\ASE_Suite.linuxamd64.tgz -> /mnt/c/Users/.../ASE_Suite.linuxamd64.tgz" || bad "windows path: $(n 'C:\Users\Example User\Downloads\ASE_Suite.linuxamd64.tgz')"
[ "$(n '/mnt/c/Users/me/Downloads/ASE_Suite.linuxamd64.tgz')" = "/mnt/c/Users/me/Downloads/ASE_Suite.linuxamd64.tgz" ] && ok "WSL: /mnt/c/... path kept as given" || bad "/mnt/c path"
[ "$(n "'/a b/c.tgz'")" = "/a b/c.tgz" ] && [ "$(n '/a\ b/c.tgz')" = "/a b/c.tgz" ] && [ "$(n '  ~/x.tgz ')" = "$HOME/x.tgz" ] && ok "quotes, dragged-in '\\ ' and ~/ handled" || bad "norm"

echo "== $P passed, $F failed"
[ "$F" = 0 ]
