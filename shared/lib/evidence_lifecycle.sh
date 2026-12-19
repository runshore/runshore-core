#!/usr/bin/env bash
# RunShore evidence lifecycle helpers.
# Evidence is preserved by default. Inventory and recovery never delete files.

_evidence_component_valid() {
    [[ "${1:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$1" != "." && "$1" != ".." ]]
}

_evidence_manifest_valid() {
    [[ -n "${1:-}" && -f "$1/manifest.tsv" && -f "$1/.runshore-evidence" && ! -L "$1" ]]
}

# evidence_run_begin ROOT CATEGORY RUN_ID
# Creates a unique run directory and an atomic TSV manifest.
evidence_run_begin() {
    local root="${1:-}" category="${2:-}" run_id="${3:-}" dir tmp stamp
    if [[ -z "$root" || -z "$category" || -z "$run_id" ]]; then
        echo "evidence_run_begin requires ROOT CATEGORY RUN_ID" >&2
        return 2
    fi
    if ! _evidence_component_valid "$category" || ! _evidence_component_valid "$run_id"; then
        echo "Evidence category and run ID must be simple path components" >&2
        return 2
    fi
    mkdir -p "$root/$category" || return 1
    dir="$root/$category/$run_id"
    if [[ -e "$dir" || -L "$dir" ]]; then
        echo "Evidence run already exists; refusing to overwrite: $dir" >&2
        return 1
    fi
    mkdir "$dir" || return 1
    stamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')" || { rmdir "$dir" 2>/dev/null; return 1; }
    tmp="$dir/manifest.tsv.tmp.$$"
    {
        printf 'format\trunshore-evidence-v1\n'
        printf 'category\t%s\n' "$category"
        printf 'run_id\t%s\n' "$run_id"
        printf 'status\tcollecting\n'
        printf 'created_utc\t%s\n' "$stamp"
        printf 'updated_utc\t%s\n' "$stamp"
    } > "$tmp" || { rm -f "$tmp"; rmdir "$dir" 2>/dev/null; return 1; }
    if ! mv "$tmp" "$dir/manifest.tsv"; then
        rm -f "$tmp"; rmdir "$dir" 2>/dev/null; return 1
    fi
    printf 'runshore-evidence-v1\n' > "$dir/.runshore-evidence" || return 1
    printf '%s\n' "$dir"
}

# evidence_run_mark RUN_DIR complete|failed|interrupted
# Atomic manifest replacement; no evidence payload is changed or removed.
evidence_run_mark() {
    local dir="${1:-}" status="${2:-}" tmp stamp
    if ! _evidence_manifest_valid "$dir"; then
        echo "Not a recognised RunShore evidence run: ${dir:-<empty>}" >&2
        return 2
    fi
    case "$status" in complete|failed|interrupted) ;; *)
        echo "Evidence status must be complete, failed, or interrupted" >&2
        return 2 ;;
    esac
    stamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')" || return 1
    tmp="$dir/manifest.tsv.tmp.$$"
    awk -F '\t' -v status="$status" -v stamp="$stamp" '
        BEGIN { seen_status=0; seen_updated=0 }
        $1 == "status" { print "status\t" status; seen_status=1; next }
        $1 == "updated_utc" { print "updated_utc\t" stamp; seen_updated=1; next }
        { print }
        END {
            if (!seen_status) print "status\t" status
            if (!seen_updated) print "updated_utc\t" stamp
        }
    ' "$dir/manifest.tsv" > "$tmp" || { rm -f "$tmp"; return 1; }
    mv "$tmp" "$dir/manifest.tsv"
}

# evidence_retention_inventory ROOT DAYS
# Lists marked evidence runs whose manifest is older than DAYS. It never deletes.
evidence_retention_inventory() {
    local root="${1:-}" days="${2:-}"
    if [[ -z "$root" || ! -d "$root" || ! "$days" =~ ^[0-9]+$ ]]; then
        echo "evidence_retention_inventory requires an existing ROOT and non-negative DAYS" >&2
        return 2
    fi
    find "$root" -type f -name manifest.tsv -mtime "+$days" -print 2>/dev/null |
    while IFS= read -r manifest; do
        local dir status
        dir="${manifest%/manifest.tsv}"
        [[ -f "$dir/.runshore-evidence" && ! -L "$dir" ]] || continue
        status="$(awk -F '\t' '$1 == "status" { print $2; exit }' "$manifest")"
        printf '%s\t%s\n' "${status:-unknown}" "$dir"
    done
}

# evidence_recover_stale ROOT DAYS
# Marks old collecting runs as interrupted. It never deletes or edits payload files.
evidence_recover_stale() {
    local root="${1:-}" days="${2:-}" manifest dir status count=0
    if [[ -z "$root" || ! -d "$root" || ! "$days" =~ ^[0-9]+$ ]]; then
        echo "evidence_recover_stale requires an existing ROOT and non-negative DAYS" >&2
        return 2
    fi
    while IFS= read -r manifest; do
        dir="${manifest%/manifest.tsv}"
        [[ -f "$dir/.runshore-evidence" && ! -L "$dir" ]] || continue
        status="$(awk -F '\t' '$1 == "status" { print $2; exit }' "$manifest")"
        if [[ "$status" == collecting ]]; then
            if evidence_run_mark "$dir" interrupted; then
                printf '[RECOVERED] %s\n' "$dir"
                count=$((count + 1))
            else
                printf '[WARN] Could not update %s\n' "$dir" >&2
            fi
        fi
    done < <(find "$root" -type f -name manifest.tsv -mtime "+$days" -print 2>/dev/null)
    printf 'Recovered interrupted evidence runs: %s\n' "$count"
}
