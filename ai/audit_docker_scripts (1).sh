#!/usr/bin/env bash
#
# audit_docker_scripts.sh
#
# Diffs every db-platform/*/deploy/docker/*.sh and observability/*/deploy/
# docker/*.sh against its real counterpart in the old repo's bootstrap/
# docker/ layout. Reports differences — does NOT overwrite anything by
# itself. Real content only gets copied after you've seen exactly what
# differs, not reconstructed from memory.
#
# Run from INSIDE platform-orchestration-next.

set -Eeuo pipefail

CURRENT_DIR_NAME="$(basename "$(pwd)")"
case "$CURRENT_DIR_NAME" in
    *next*) : ;;
    *)
        echo "[ERROR] Not in the destination repo. Refusing to run." >&2
        exit 1
        ;;
esac

SRC_REPO="${1:-../platform-orchestration}"
DIFF_COUNT=0
SAME_COUNT=0
MISSING_COUNT=0

check() {
    local old_path="$1" new_path="$2"

    if [[ ! -f "$new_path" ]]; then
        echo "[MISSING IN -next] $new_path"
        MISSING_COUNT=$((MISSING_COUNT + 1))
        return
    fi
    if [[ ! -f "$old_path" ]]; then
        echo "[MISSING IN OLD REPO] $old_path (can't compare)"
        return
    fi

    if diff -q "$old_path" "$new_path" >/dev/null 2>&1; then
        SAME_COUNT=$((SAME_COUNT + 1))
    else
        echo
        echo "=== DIFFERS: $new_path ==="
        echo "--- old repo: $old_path"
        echo "+++ -next:    $new_path"
        diff "$old_path" "$new_path" || true
        DIFF_COUNT=$((DIFF_COUNT + 1))
    fi
}

echo "=== Database platforms (docker) ==="
for db in postgres mysql mongodb sybase; do
    for f in deploy.sh destroy.sh validate.sh runtime.env; do
        check "$SRC_REPO/database-platforms/$db/bootstrap/docker/$f" \
              "db-platform/$db/deploy/docker/$f"
    done
done

echo
echo "=== Observability tools (docker) ==="
for tool in pmm newrelic splunk cloudwatch; do
    for f in deploy.sh destroy.sh validate.sh runtime.env; do
        check "$SRC_REPO/observability/$tool/monitor/docker/$f" \
              "observability/$tool/deploy/docker/$f"
    done
done

echo
echo "=================================================="
echo " AUDIT COMPLETE"
echo "=================================================="
echo "Identical:        $SAME_COUNT"
echo "DIFFERENT:        $DIFF_COUNT"
echo "Missing in -next: $MISSING_COUNT"
echo
if [[ "$DIFF_COUNT" -gt 0 || "$MISSING_COUNT" -gt 0 ]]; then
    echo "Nothing was changed. Review the diffs above, then re-copy the"
    echo "specific files that need it directly from the old repo — e.g.:"
    echo "  cp \$SRC_REPO/database-platforms/<db>/bootstrap/docker/<file> db-platform/<db>/deploy/docker/<file>"
fi
