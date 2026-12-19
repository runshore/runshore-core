#!/usr/bin/env bash
###############################################################################
# scripts/install/sap_media_offer.sh   (runshore-sap-media-v1)
# Offer the customer's SAP ASE installer to RunShore -- the same question and rules on every platform.
#   sap_media_offer.sh local REPO     Linux / WSL 2: validate, stage into REPO (local copy; /mnt/c ok)
#   sap_media_offer.sh lima:VM REPO   macOS: validate on the Mac, copy into the Lima VM (limactl copy,
#                                     no host mount), stage there, the VM's sha256 must equal the Mac's
#   1. what RunShore already has (scripts/install/sap_media.sh resolve)
#   2. the question (setup/messages/sap_ase.txt) -- or RUNSHORE_SAP_ASE_INSTALLER=/path, unattended
#   3. validate (nothing unpacked), stage with the same helper, checksums compared
# An existing setting that points to a valid installer is used and nothing is staged; one that points
# nowhere is replaced by the staged copy (said on screen; secrets.env backed up; values never shown).
# RunShore does not download, bundle or redistribute SAP installation media.
# Never stops setup: any problem is reported (RS-SAP codes) and setup continues without Sybase.
# Test hooks: RUNSHORE_SAP_SUGGEST overrides the suggested file; RUNSHORE_SAP_TEST_TTY=1 asks even when
# stdin is not a terminal (tests feed the answers).
###############################################################################
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SM="$DIR/sap_media.sh"
MSG="$DIR/../../setup/messages/sap_ase.txt"
USAGE="usage: sap_media_offer.sh local|lima:VM REPO"
NORM_MODE=0; [ "${1:-}" = --norm ] && { NORM_MODE=1; NORM_PATH="${2-}"; set -- local /unused; }   # test hook: print a normalised path
TARGET="${1:?$USAGE}"
GR="${2:?$USAGE}"
NAME="ASE_Suite.linuxamd64.tgz"
case "$TARGET" in
    local)  MODE=local ;;
    lima:?*) MODE=lima; VM="${TARGET#lima:}" ;;
    *) echo "$USAGE" >&2; exit 64 ;;
esac

if [ "$MODE" = lima ]; then
    GSM="/tmp/runshore-sap_media.sh"
    G() { limactl shell "$VM" bash -lc "$1" </dev/null; }
    WHERE="the VM"
else
    GSM="$SM"
    G() { bash -c "$1" </dev/null; }
    WHERE="RunShore"
fi
INC="$GR/software/sybase/media/.incoming"

say() { printf '  %s\n' "$*"; }
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }  # quote for the target shell
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
cleanup() { [ "$MODE" = lima ] && { G "rm -rf $(q "$INC") $GSM" >/dev/null 2>&1 || true; }; return 0; }
done_without() {
    [ -n "${1:-}" ] && say "$1"
    say "Continuing without Sybase. To add it later, run setup again (help: docs/customer/SAP_ASE_SETUP.md)."
    cleanup; exit 0
}
norm() { # a path as typed or dragged in: quotes, "\ " escapes, ~/, surrounding spaces, C:\... on WSL
    local p="$1"
    p="${p#"${p%%[![:space:]]*}"}"; p="${p%"${p##*[![:space:]]}"}"
    case "$p" in \'*\') p="${p#\'}"; p="${p%\'}" ;; \"*\") p="${p#\"}"; p="${p%\"}" ;; esac
    case "$p" in
        [A-Za-z]:\\*|[A-Za-z]:/*)   # a Windows path (WSL): C:\Users\me\Downloads\...
            if command -v wslpath >/dev/null 2>&1; then p="$(wslpath -u "$p" 2>/dev/null || printf '%s' "$p")"
            else local d; d="$(printf '%s' "${p%%:*}" | tr 'A-Z' 'a-z')"; p="/mnt/$d$(printf '%s' "${p#?:}" | tr '\\' '/')"; fi ;;
        *) p="$(printf '%s' "$p" | sed 's/\\ / /g')" ;;
    esac
    case "$p" in "~/"*) p="$HOME/${p#\~/}" ;; esac
    printf '%s' "$p"
}
suggestion() { # a likely file to offer: RUNSHORE_SAP_SUGGEST, ~/Downloads, or (WSL) the Windows Downloads folder
    local c
    if [ -n "${RUNSHORE_SAP_SUGGEST+set}" ]; then [ -f "$RUNSHORE_SAP_SUGGEST" ] && printf '%s' "$RUNSHORE_SAP_SUGGEST"; return 0; fi
    for c in "$HOME/Downloads/$NAME" /mnt/c/Users/*/Downloads/"$NAME"; do
        [ -f "$c" ] && { printf '%s' "$c"; return 0; }
    done
    return 0
}

[ "$NORM_MODE" = 1 ] && { norm "$NORM_PATH"; echo; exit 0; }

echo
[ -f "$MSG" ] && cat "$MSG"
echo

# 1. What RunShore already has. On macOS the helper is copied in, so an older VM uses the same rule.
if [ "$MODE" = lima ]; then
    limactl copy "$SM" "$VM:$GSM" </dev/null || done_without "[RS-SAP-006] Could not copy the media helper into the VM '$VM'."
fi
RES="$(G "bash $(q "$GSM") resolve $(q "$GR") 2>/dev/null; true")"
SRC="$(field "$RES" source)"; STATUS="$(field "$RES" status)"; HAVE="$(field "$RES" archive)"
OLD_SETTING_BAD=0
if [ "$SRC" = setting ]; then
    if [ "$STATUS" = found ] && G "bash $(q "$GSM") validate $(q "$HAVE") >/dev/null"; then
        say "[OK] The SAP ASE Installer Folder setting points to a valid installer:"
        say "     $HAVE"
        say "     Nothing to stage. (To use another installer, change or clear the setting in ADMIN.)"
        cleanup; exit 0
    fi
    OLD_SETTING_BAD=1
    say "[RS-SAP-008] The SAP ASE Installer Folder setting points to no valid installer:"
    say "     $HAVE"
    say "     If you give an installer now, it is staged and the setting is changed to point to it."
elif [ "$STATUS" = found ]; then
    say "[OK] An installer is already staged in $WHERE: $HAVE"
    say "     Press Enter to keep it, or give another installer to replace it."
fi
keep_or_skip() { # no answer: keep a staged installer, else skip Sybase
    if [ "$STATUS" = found ] && [ "$OLD_SETTING_BAD" = 0 ]; then say "[OK] Keeping the installer already staged."; cleanup; exit 0; fi
    done_without "$1"
}

# 2. Which file: RUNSHORE_SAP_ASE_INSTALLER (unattended), else ask.
FILE=""; SRC_SHA=""
check_file() { # FILE -> SRC_SHA; the helper prints [RS-SAP-00N] with the action on failure
    local out
    echo "  Checking $1 (reads the whole file once; nothing is unpacked)..."
    out="$(bash "$SM" validate "$1")" || return 1
    SRC_SHA="$(field "$out" sha256)"
    [ -n "$SRC_SHA" ]
}
if [ -n "${RUNSHORE_SAP_ASE_INSTALLER+set}" ]; then
    FILE="$(norm "$RUNSHORE_SAP_ASE_INSTALLER")"
    [ -n "$FILE" ] || keep_or_skip "RUNSHORE_SAP_ASE_INSTALLER is empty: Sybase skipped."
    say "Using RUNSHORE_SAP_ASE_INSTALLER: $FILE"
    check_file "$FILE" || done_without "This file cannot be used (see the message above)."
elif [ -t 0 ] || [ -n "${RUNSHORE_SAP_TEST_TTY:-}" ]; then
    SUG="$(suggestion)"
    tries=0
    while :; do
        tries=$((tries + 1))
        [ -n "$SUG" ] && say "Found: $SUG  (type d and Enter to use it)"
        printf '  Path to your SAP ASE installer (%s), or Enter to skip: ' "$NAME"
        IFS= read -r ans || ans=""
        [ -n "$SUG" ] && [ "$ans" = d ] && ans="$SUG"
        FILE="$(norm "$ans")"
        [ -n "$FILE" ] || keep_or_skip "Sybase skipped."
        check_file "$FILE" && break
        [ $tries -ge 3 ] && done_without "Three tries without a usable installer."
        say "Give another path, or press Enter to skip Sybase."
    done
else
    keep_or_skip "No terminal to ask in. For an unattended run, set RUNSHORE_SAP_ASE_INSTALLER=/path/to/$NAME."
fi
say "[OK] Archive checked: safe, setup.bin at the top. sha256 $SRC_SHA"

# 3. Stage it (macOS: copy into the VM first).
if [ "$STATUS" = found ] && [ "$OLD_SETTING_BAD" = 0 ] && [ "$(G "shasum -a 256 $(q "$HAVE") 2>/dev/null || sha256sum $(q "$HAVE")" | cut -c1-64)" = "$SRC_SHA" ]; then
    say "[OK] $WHERE already has this exact installer (same sha256). Nothing to copy."
    cleanup; exit 0
fi
if [ "$MODE" = lima ]; then
    BYTES="$(wc -c < "$FILE" | tr -d ' ')"
    NEED_KIB=$(( 2 * (BYTES / 1024) + 1048576 ))   # the copy in, the staged copy, 1 GiB spare
    G "mkdir -p $(q "$INC")" || done_without "[RS-SAP-006] Cannot create $INC in the VM."
    FREE_KIB="$(G "df -Pk $(q "$GR") | awk 'NR==2 {print \$4}'")"
    [ -n "$FREE_KIB" ] && [ "$FREE_KIB" -gt "$NEED_KIB" ] || done_without \
        "[RS-SAP-006] Not enough free space in the VM: need $(( NEED_KIB / 1024 )) MiB, have $(( ${FREE_KIB:-0} / 1024 )) MiB. Free some space in the VM, then run setup again. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-006."
    echo "  Copying the installer into the VM ($(( BYTES / 1048576 )) MiB)..."
    limactl copy "$FILE" "$VM:$INC/$NAME" </dev/null || done_without \
        "[RS-SAP-006] Copying into the VM failed. Check the VM is running and has free space, then run setup again. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-006."
    STAGE_FROM="$INC/$NAME"
    echo "  Staging it in the VM (checks it again there, then copies it into place)..."
else
    STAGE_FROM="$FILE"
    echo "  Staging it (checks it again, copies it into software/sybase/media, compares checksums)..."
fi
OUT="$(G "bash $(q "$GSM") stage $(q "$STAGE_FROM") $(q "$GR")")" || done_without "Staging failed (see the message above)."
DEST_SHA="$(field "$OUT" sha256)"; STAGED="$(field "$OUT" staged)"
if [ "$DEST_SHA" != "$SRC_SHA" ]; then
    G "rm -f $(q "$STAGED")"
    done_without "[RS-SAP-007] The staged copy does not match your file (sha256 $DEST_SHA, expected $SRC_SHA). It was removed. Run setup again. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-007."
fi
say "[OK] Staged: $STAGED"
if [ "$MODE" = lima ]; then say "     sha256 matches the Mac: $SRC_SHA"; else say "     sha256 matches your file: $SRC_SHA"; fi

# The earlier setting pointed nowhere: point it at the staged copy (other lines untouched, values never shown).
if [ "$OLD_SETTING_BAD" = 1 ]; then
    SE="$GR/shared/secrets/runtime/secrets.env"
    if G "set -e; f=$(q "$SE"); cp -p \"\$f\" \"\$f.bak-\$(date +%Y%m%d-%H%M%S)\"; awk -v v=$(q "$GR/software/sybase/media") 'BEGIN{d=0} /^SYBASE_ASE_MEDIA=/{ if(!d){print \"SYBASE_ASE_MEDIA=\" v; d=1}; next } {print} END{ if(!d) print \"SYBASE_ASE_MEDIA=\" v }' \"\$f\" > \"\$f.new\"; chmod --reference=\"\$f\" \"\$f.new\" 2>/dev/null || chmod 600 \"\$f.new\"; mv \"\$f.new\" \"\$f\""; then
        say "[OK] SAP ASE Installer Folder setting changed to: $GR/software/sybase/media (the old file was backed up)."
    else
        say "[WARN] Could not update the SAP ASE Installer Folder setting. Clear it in ADMIN so the staged copy is used."
    fi
fi
cleanup
exit 0
