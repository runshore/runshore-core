#!/usr/bin/env bash
###############################################################################
# scripts/install/macos_sap_media.sh   (runshore-sap-media-v1)
# macOS: offer the customer's SAP ASE installer to the RunShore VM. Run by macos_lima.sh after the
# source is in the VM and before setup runs there (setup installs Podman only when it finds media).
#   1. what the VM already has (scripts/install/sap_media.sh resolve, inside the VM)
#   2. the question (setup/messages/sap_ase.txt) -- or RUNSHORE_SAP_ASE_INSTALLER=/path, unattended
#   3. validate on the Mac (nothing unpacked), copy into the VM, stage it there with the same helper
#   4. the VM's copy must have the Mac file's sha256
# The Mac filesystem is never mounted in the VM: the file is copied with limactl copy.
# RunShore does not download, bundle or redistribute SAP installation media.
# Never stops setup: any problem is reported and setup continues without Sybase.
#   macos_sap_media.sh VM GUEST_REPO
# Test hooks: RUNSHORE_SAP_SUGGEST overrides the suggested file (default ~/Downloads/ASE_Suite.linuxamd64.tgz);
# RUNSHORE_SAP_TEST_TTY=1 asks even when stdin is not a terminal (tests feed the answers).
###############################################################################
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SM="$DIR/sap_media.sh"
MSG="$DIR/../../setup/messages/sap_ase.txt"
VM="${1:?usage: macos_sap_media.sh VM GUEST_REPO}"
GR="${2:?usage: macos_sap_media.sh VM GUEST_REPO}"
NAME="ASE_Suite.linuxamd64.tgz"
GSM="/tmp/runshore-sap_media.sh"
INC="$GR/software/sybase/media/.incoming"
SUGGEST="${RUNSHORE_SAP_SUGGEST:-$HOME/Downloads/$NAME}"

G() { limactl shell "$VM" bash -lc "$1" </dev/null; }
say() { printf '  %s\n' "$*"; }
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }  # quote for the VM shell
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
cleanup() { G "rm -rf $(q "$INC") $GSM" >/dev/null 2>&1 || true; }
done_without() {
    [ -n "${1:-}" ] && say "$1"
    say "Continuing without Sybase. To add it later, run setup again (help: docs/customer/SAP_ASE_SETUP.md)."
    cleanup; exit 0
}
norm() { # a path as typed or dragged in: quotes, "\ " escapes, ~/, surrounding spaces
    local p="$1"
    p="${p#"${p%%[![:space:]]*}"}"; p="${p%"${p##*[![:space:]]}"}"
    case "$p" in \'*\') p="${p#\'}"; p="${p%\'}" ;; \"*\") p="${p#\"}"; p="${p%\"}" ;; esac
    p="$(printf '%s' "$p" | sed 's/\\ / /g')"
    case "$p" in "~/"*) p="$HOME/${p#\~/}" ;; esac
    printf '%s' "$p"
}

echo
[ -f "$MSG" ] && cat "$MSG"
echo

# 1. What the VM already has. The helper is copied in, so an older installation uses the same rule.
limactl copy "$SM" "$VM:$GSM" </dev/null || done_without "[RS-SAP-006] Could not copy the media helper into the VM '$VM'."
RES="$(G "bash $GSM resolve $(q "$GR") 2>/dev/null; true")"
SRC="$(field "$RES" source)"; STATUS="$(field "$RES" status)"; HAVE="$(field "$RES" archive)"
OLD_SETTING_BAD=0
if [ "$SRC" = setting ]; then
    if [ "$STATUS" = found ] && G "bash $GSM validate $(q "$HAVE") >/dev/null"; then
        say "[OK] The SAP ASE Installer Folder setting points to a valid installer in the VM:"
        say "     $HAVE"
        say "     Nothing to stage. (To use another installer, change or clear the setting in ADMIN.)"
        cleanup; exit 0
    fi
    OLD_SETTING_BAD=1
    say "[RS-SAP-008] The SAP ASE Installer Folder setting points to no valid installer:"
    say "     $HAVE"
    say "     If you give an installer now, it is staged and the setting is changed to point to it."
elif [ "$STATUS" = found ]; then
    say "[OK] An installer is already staged in the VM: $HAVE"
    say "     Press Enter to keep it, or give another installer to replace it."
fi

# 2. Which file: RUNSHORE_SAP_ASE_INSTALLER (unattended), else ask.
FILE=""; MAC_SHA=""
check_on_mac() { # FILE -> MAC_SHA; the helper prints [RS-SAP-00N] with the action on failure
    local out
    echo "  Checking $1 (reads the whole file once; nothing is unpacked)..."
    out="$(bash "$SM" validate "$1")" || return 1
    MAC_SHA="$(field "$out" sha256)"
    [ -n "$MAC_SHA" ]
}
if [ -n "${RUNSHORE_SAP_ASE_INSTALLER+set}" ]; then
    FILE="$(norm "$RUNSHORE_SAP_ASE_INSTALLER")"
    if [ -z "$FILE" ]; then
        [ "$STATUS" = found ] && [ "$OLD_SETTING_BAD" = 0 ] && { say "[OK] Keeping the installer already staged."; cleanup; exit 0; }
        done_without "RUNSHORE_SAP_ASE_INSTALLER is empty: Sybase skipped."
    fi
    say "Using RUNSHORE_SAP_ASE_INSTALLER: $FILE"
    check_on_mac "$FILE" || done_without "This file cannot be used (see the message above)."
elif [ -t 0 ] || [ -n "${RUNSHORE_SAP_TEST_TTY:-}" ]; then
    tries=0
    while :; do
        tries=$((tries + 1))
        if [ -f "$SUGGEST" ]; then
            say "Found: $SUGGEST  (type d and Enter to use it)"
        fi
        printf '  Path to your SAP ASE installer (%s), or Enter to skip: ' "$NAME"
        IFS= read -r ans || ans=""
        if [ -f "$SUGGEST" ] && [ "$ans" = d ]; then ans="$SUGGEST"; fi
        FILE="$(norm "$ans")"
        if [ -z "$FILE" ]; then
            [ "$STATUS" = found ] && [ "$OLD_SETTING_BAD" = 0 ] && { say "[OK] Keeping the installer already staged."; cleanup; exit 0; }
            done_without "Sybase skipped."
        fi
        check_on_mac "$FILE" && break
        [ $tries -ge 3 ] && done_without "Three tries without a usable installer."
        say "Give another path, or press Enter to skip Sybase."
    done
else
    [ "$STATUS" = found ] && [ "$OLD_SETTING_BAD" = 0 ] && { say "[OK] Keeping the installer already staged."; cleanup; exit 0; }
    done_without "No terminal to ask in. For an unattended run, set RUNSHORE_SAP_ASE_INSTALLER=/path/to/$NAME."
fi
say "[OK] Archive checked on the Mac: safe, setup.bin at the top. sha256 $MAC_SHA"

# 3. Copy into the VM and stage it there.
if [ "$STATUS" = found ] && [ "$OLD_SETTING_BAD" = 0 ] && [ "$(G "shasum -a 256 $(q "$HAVE") 2>/dev/null || sha256sum $(q "$HAVE")" | cut -c1-64)" = "$MAC_SHA" ]; then
    say "[OK] The VM already has this exact installer (same sha256). Nothing to copy."
    cleanup; exit 0
fi
BYTES="$(wc -c < "$FILE" | tr -d ' ')"
NEED_KIB=$(( 2 * (BYTES / 1024) + 1048576 ))   # the copy in, the staged copy, 1 GiB spare
G "mkdir -p $(q "$INC")" || done_without "[RS-SAP-006] Cannot create $INC in the VM."
FREE_KIB="$(G "df -Pk $(q "$GR") | awk 'NR==2 {print \$4}'")"
[ -n "$FREE_KIB" ] && [ "$FREE_KIB" -gt "$NEED_KIB" ] || done_without \
    "[RS-SAP-006] Not enough free space in the VM: need $(( NEED_KIB / 1024 )) MiB, have $(( ${FREE_KIB:-0} / 1024 )) MiB. Free some space in the VM, then run setup again. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-006."
echo "  Copying the installer into the VM ($(( BYTES / 1048576 )) MiB)..."
limactl copy "$FILE" "$VM:$INC/$NAME" </dev/null || done_without \
    "[RS-SAP-006] Copying into the VM failed. Check the VM is running and has free space, then run setup again. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-006."
echo "  Staging it in the VM (checks it again there, then copies it into place)..."
OUT="$(G "bash $GSM stage $(q "$INC/$NAME") $(q "$GR")")" || done_without "Staging in the VM failed (see the message above)."
VM_SHA="$(field "$OUT" sha256)"; STAGED="$(field "$OUT" staged)"

# 4. The VM's copy must be the Mac's file.
if [ "$VM_SHA" != "$MAC_SHA" ]; then
    G "rm -f $(q "$STAGED")"
    done_without "[RS-SAP-007] The copy in the VM does not match the file on the Mac (sha256 $VM_SHA, expected $MAC_SHA). It was removed. Run setup again. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-007."
fi
say "[OK] Staged in the VM: $STAGED"
say "     sha256 matches the Mac: $MAC_SHA"

# The earlier setting pointed nowhere: point it at the staged copy (other lines untouched, values never shown).
if [ "$OLD_SETTING_BAD" = 1 ]; then
    SE="$GR/shared/secrets/runtime/secrets.env"
    if G "set -e; f=$(q "$SE"); cp -p \"\$f\" \"\$f.bak-\$(date +%Y%m%d-%H%M%S)\"; awk -v v=$(q "$GR/software/sybase/media") 'BEGIN{d=0} /^SYBASE_ASE_MEDIA=/{ if(!d){print \"SYBASE_ASE_MEDIA=\" v; d=1}; next } {print} END{ if(!d) print \"SYBASE_ASE_MEDIA=\" v }' \"\$f\" > \"\$f.new\"; chmod --reference=\"\$f\" \"\$f.new\" 2>/dev/null || true; mv \"\$f.new\" \"\$f\""; then
        say "[OK] SAP ASE Installer Folder setting changed to: $GR/software/sybase/media (the old file was backed up)."
    else
        say "[WARN] Could not update the SAP ASE Installer Folder setting. Clear it in ADMIN so the staged copy is used."
    fi
fi
cleanup
exit 0
