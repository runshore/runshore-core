#!/usr/bin/env bash
# scripts/install/sap_media.sh -- SAP ASE installer media: one rule for where it is, one check
# of the archive, one way to stage it. Used by setup (Linux/WSL), macos_lima.sh (macOS host),
# sap_status.sh and the Sybase image build. Runs on Linux (GNU tar) and macOS (bash 3.2, bsdtar).
#
# RunShore never downloads, bundles or redistributes SAP software: this only handles the file
# the customer downloaded from SAP with their own licence.
#
#   sap_media.sh resolve  [REPO]        where the installer is:  folder=, archive=, source=, status=
#   sap_media.sh validate FILE          check the archive; prints sha256= on success
#   sap_media.sh stage    FILE [REPO]   validate, copy to REPO/software/sybase/media/, verify sha256
#
# Exit 0 = OK. On failure: one line "[RS-SAP-00N] cause" and one line "  action", exit N.
#   RS-SAP-001 installer file not found or not readable
#   RS-SAP-002 not a gzip-compressed tar archive (or the archive is damaged)
#   RS-SAP-003 archive contains an absolute path or a ".." path
#   RS-SAP-004 archive contains a link pointing outside the installer folder
#   RS-SAP-005 setup.bin is not at the top of the archive (not the SAP ASE installer, or repackaged)
#   RS-SAP-006 not enough free disk space to stage the installer
#   RS-SAP-007 the staged copy does not match the original (checksum differs)
#   RS-SAP-008 the "SAP ASE Installer Folder" setting points to a place with no installer
# Details for each: docs/customer/TROUBLESHOOTING.md (section names are the codes).
# runshore-sap-media-v1
set -uo pipefail

ARCHIVE_NAME="ASE_Suite.linuxamd64.tgz"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_REPO="$(cd "$HERE/../.." && pwd)"

err() { # code, cause, action
    printf '[%s] %s\n  %s\n  See docs/customer/TROUBLESHOOTING.md, section %s.\n' "$1" "$2" "$3" "$1" >&2
    exit "$((10#${1##*-}))"
}
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
    else shasum -a 256 "$1" | awk '{print $1}'; fi
}
free_kib() { df -Pk "$1" 2>/dev/null | awk 'NR==2 {print $4}'; }
size_kib() { local b; b="$(wc -c < "$1" | tr -d ' ')"; echo $(( (b + 1023) / 1024 )); }

# a link target is safe when, from the link's own folder, it never climbs above the archive root
link_escapes() { # entry-name target -> exit 0 if it escapes
    awk -v name="$1" -v target="$2" 'BEGIN {
        if (substr(target, 1, 1) == "/") exit 0
        n = split(name, p, "/"); depth = 0
        for (i = 1; i < n; i++) if (p[i] != "" && p[i] != ".") depth++
        m = split(target, t, "/")
        for (i = 1; i <= m; i++) {
            if (t[i] == "..") { depth--; if (depth < 0) exit 0 }
            else if (t[i] != "" && t[i] != ".") depth++
        }
        exit 1
    }'
}

validate() {
    local f="$1" list verbose bad
    [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || err RS-SAP-001 \
        "SAP ASE installer not found or not readable: ${f:-<empty>}" \
        "Check the path. The file is ${ARCHIVE_NAME}, downloaded from the SAP Software Download Center."
    echo "  checking archive (reads the whole file once)..." >&2
    # one pass reads every entry; tar fails on a damaged or non-gzip file
    local warn; warn="$(mktemp)"
    verbose="$(LC_ALL=C tar -tzvf "$f" 2>"$warn")" || { rm -f "$warn"; err RS-SAP-002 \
        "Not a gzip-compressed tar archive, or the file is damaged: $f" \
        "Download ${ARCHIVE_NAME} again from SAP; do not unpack or repack it."; }
    # GNU tar quietly rewrites unsafe names and link targets in its listing and only warns:
    # "Removing leading `../../' from member names / hard link targets". Treat that as unsafe.
    if grep -q 'Removing leading .* from member names' "$warn"; then rm -f "$warn"; err RS-SAP-003 \
        "The archive contains an unsafe path ($(sed -n 's/^tar: //p' "$warn" | head -n 1))" \
        "Use the original ${ARCHIVE_NAME} from SAP. RunShore will not unpack this file."; fi
    if grep -q 'Removing leading .* from .*link targets' "$warn"; then rm -f "$warn"; err RS-SAP-004 \
        "The archive contains a link that points outside it ($(sed -n 's/^tar: //p' "$warn" | head -n 1))" \
        "Use the original ${ARCHIVE_NAME} from SAP. RunShore will not unpack this file."; fi
    rm -f "$warn"
    list="$(LC_ALL=C tar -tzf "$f" 2>/dev/null)" || err RS-SAP-002 \
        "Not a gzip-compressed tar archive, or the file is damaged: $f" \
        "Download ${ARCHIVE_NAME} again from SAP; do not unpack or repack it."
    bad="$(printf '%s\n' "$list" | awk '/^\// || /(^|\/)\.\.(\/|$)/ {print; exit}')"
    [ -z "$bad" ] || err RS-SAP-003 \
        "The archive contains an unsafe path: $bad" \
        "Use the original ${ARCHIVE_NAME} from SAP. RunShore will not unpack this file."
    # links: GNU "name -> target" / "name link to target"; bsdtar the same words
    bad="$(printf '%s\n' "$verbose" | awk '
        /^[lh]/ {
            line = $0
            if (index(line, " -> ")) { sep = " -> " } else if (index(line, " link to ")) { sep = " link to " } else next
            k = index(line, sep); left = substr(line, 1, k - 1); target = substr(line, k + length(sep))
            nf = split(left, w, " "); name = w[nf]
            print name "\t" target
        }')"
    if [ -n "$bad" ]; then
        while IFS="$(printf '\t')" read -r name target; do
            [ -n "$name" ] || continue
            if link_escapes "$name" "$target"; then
                err RS-SAP-004 "The archive contains a link that points outside it: $name -> $target" \
                    "Use the original ${ARCHIVE_NAME} from SAP. RunShore will not unpack this file."
            fi
        done <<EOF
$bad
EOF
    fi
    printf '%s\n' "$list" | grep -qxE '(\./)?setup\.bin' || err RS-SAP-005 \
        "setup.bin is not at the top of the archive: this is not the SAP ASE installer (or it was repackaged)." \
        "Use ${ARCHIVE_NAME} exactly as downloaded from SAP (Linux on x86_64)."
    echo "  archive OK: $(printf '%s\n' "$list" | wc -l | tr -d ' ') entries, setup.bin at the top, no unsafe paths or links" >&2
    echo "sha256=$(sha256_of "$f")"
}

resolve() { # prints folder= archive= source= status=
    local repo="${1:-$DEFAULT_REPO}" set="" folder archive source status
    if [ -n "${SYBASE_ASE_MEDIA:-}" ]; then set="$SYBASE_ASE_MEDIA"
    elif [ -f "$repo/shared/secrets/runtime/secrets.env" ]; then
        set="$(sed -n 's/^SYBASE_ASE_MEDIA=//p' "$repo/shared/secrets/runtime/secrets.env" | tail -n 1)"
        set="${set%\"}"; set="${set#\"}"
    fi
    case "$set" in "~/"*) set="$HOME/${set#\~/}" ;; esac
    if [ -n "$set" ]; then
        source=setting
        case "$set" in
            *.tgz|*.tar.gz) folder="$(dirname "$set")"; archive="$set" ;;
            *) folder="${set%/}"; archive="${set%/}/$ARCHIVE_NAME" ;;
        esac
    else
        source=default; folder="$repo/software/sybase/media"; archive="$folder/$ARCHIVE_NAME"
    fi
    if [ -f "$archive" ]; then status=found; else status=missing; fi
    printf 'folder=%s\narchive=%s\nsource=%s\nstatus=%s\n' "$folder" "$archive" "$source" "$status"
    if [ "$source" = setting ] && [ "$status" = missing ]; then
        printf '[RS-SAP-008] The "SAP ASE Installer Folder" setting points to a place with no installer: %s\n  Fix or clear the setting in ADMIN, or give setup the installer again.\n  See docs/customer/TROUBLESHOOTING.md, section RS-SAP-008.\n' "$set" >&2
        return 8
    fi
    return 0
}

stage() { # FILE [REPO]
    local src="$1" repo="${2:-$DEFAULT_REPO}" dest_dir dest want got need have
    want="$(validate "$src" | sed -n 's/^sha256=//p')" || exit $?
    [ -n "$want" ] || exit 2
    dest_dir="$repo/software/sybase/media"; dest="$dest_dir/$ARCHIVE_NAME"
    mkdir -p "$dest_dir" || err RS-SAP-006 "Cannot create $dest_dir" "Check the disk and permissions of the RunShore folder."
    if [ -f "$dest" ] && [ "$(sha256_of "$dest")" = "$want" ]; then
        echo "  already staged (same file): $dest" >&2; echo "staged=$dest"; echo "sha256=$want"; return 0
    fi
    need="$(size_kib "$src")"; have="$(free_kib "$dest_dir")"
    [ -n "$have" ] && [ "$have" -gt $(( need + 1048576 )) ] || err RS-SAP-006 \
        "Not enough free space in $dest_dir: need $(( need / 1024 + 1024 )) MiB, have $(( ${have:-0} / 1024 )) MiB." \
        "Free some disk space (the Sybase image build needs about 10 GiB more later), then run setup again."
    echo "  copying to $dest ..." >&2
    cp "$src" "$dest.partial" && mv -f "$dest.partial" "$dest" || { rm -f "$dest.partial"; err RS-SAP-006 "Copy to $dest failed" "Check free space and permissions, then run setup again."; }
    got="$(sha256_of "$dest")"
    [ "$got" = "$want" ] || { rm -f "$dest"; err RS-SAP-007 "The staged copy does not match the original (sha256 $got, expected $want)." "Run setup again; if it repeats, check the disk."; }
    echo "  staged and verified (sha256 matches)" >&2
    echo "staged=$dest"; echo "sha256=$want"
}

case "${1:-}" in
    resolve)  shift; resolve "$@" ;;
    validate) shift; validate "${1:-}" ;;
    stage)    shift; stage "${1:-}" "${2:-}" ;;
    *) echo "usage: sap_media.sh resolve [REPO] | validate FILE | stage FILE [REPO]" >&2; exit 64 ;;
esac
