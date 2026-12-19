#!/usr/bin/env bash
###############################################################################
# shared/lib/idempotent_destroy.sh
#
# Idempotent teardown helpers for database destroy scripts (host directories, workload stop).
#
# Contract for every helper:
#   - Resource absent           -> [INFO] ... already absent, return 0
#   - Resource removed          -> [PASS] ... removed,        return 0
#   - Resource still present    -> [FAIL] ... + real error,   return 1
#
# Running a destroy script twice in a row must succeed both times.
# Errors are never silenced: if removal fails, the failure is shown.
###############################################################################

# Guard against double-sourcing.
[[ -n "${__IDEMPOTENT_DESTROY_LOADED:-}" ]] && return 0
__IDEMPOTENT_DESTROY_LOADED=1

###############################################################################
# Host data directories (bind mounts)
#
# Refuses to delete anything that is empty, "/", $HOME itself, or outside the
# allowed root. Symlinks are resolved before the check.
###############################################################################

destroy_directory()
{
    local dir="${1:-}"
    local allowed_root="${2:-}"
    local real_dir real_root

    if [[ -z "${dir}" || -z "${allowed_root}" ]]; then
        echo "[FAIL] destroy_directory: directory and allowed root are both required"
        return 1
    fi

    if [[ ! -e "${dir}" ]]; then
        echo "[INFO] Directory ${dir} already absent"
        return 0
    fi

    real_dir="$(cd "${dir}" && pwd -P)" || {
        echo "[FAIL] Cannot resolve ${dir}"
        return 1
    }
    real_root="$(cd "${allowed_root}" 2>/dev/null && pwd -P)" || {
        echo "[FAIL] Allowed root ${allowed_root} does not exist"
        return 1
    }

    if [[ "${real_dir}" == "/" || "${real_dir}" == "${HOME}" || "${real_dir}" == "${real_root}" ]]; then
        echo "[FAIL] Refusing to delete protected path: ${real_dir}"
        return 1
    fi

    case "${real_dir}/" in
        "${real_root}/"*) ;;
        *)
            echo "[FAIL] Refusing to delete ${real_dir}: outside ${real_root}"
            return 1
            ;;
    esac

    rm -rf "${real_dir}"

    if [[ -e "${real_dir}" ]]; then
        echo "[FAIL] Directory ${real_dir} could not be removed"
        return 1
    fi

    echo "[PASS] Directory ${real_dir} removed"
}

###############################################################################
# Final verification
#
# Usage: verify_destroyed dir:<path> ...
# Returns 1 if anything listed still exists.
###############################################################################

verify_destroyed()
{
    local item kind value remaining=0

    for item in "$@"; do
        kind="${item%%:*}"
        value="${item#*:}"
        case "${kind}" in
            dir)       [[ -e "${value}" ]]         && { echo "[FAIL] Still present: directory ${value}"; remaining=1; } ;;
            *)         echo "[FAIL] verify_destroyed: unknown kind '${kind}'"; remaining=1 ;;
        esac
    done

    if (( remaining == 0 )); then
        echo "[PASS] All resources verified absent"
    fi
    return "${remaining}"
}

###############################################################################
# Workload teardown (call FIRST in every database destroy, all scopes)
#
# Usage: stop_workload_if_present <root_dir> <database> <scope>
# Prefers db-platform/<db>/workload/<scope>/stop.sh; falls back to the
# scope-dispatching db-platform/<db>/workload/stop.sh.
# The scope is passed to the stop script explicitly (SCOPE=...), so it never
# falls back to a stale runtime/state/scope.json. For the kubernetes family,
# an inherited SCOPE of aws|azure|gcp is preserved.
# No stop script -> [INFO], success. Stop script fails -> [FAIL], abort destroy.
###############################################################################

stop_workload_if_present()
{
    local root="${1:?root dir required}" db="${2:?database required}" scope="${3:?scope required}"
    local scoped="${root}/db-platform/${db}/workload/${scope}/stop.sh"
    local generic="${root}/db-platform/${db}/workload/stop.sh"
    local stop_script="" effective_scope="${scope}"

    if [[ "${scope}" == "kubernetes" ]]; then
        case "${SCOPE:-}" in aws|azure|gcp) effective_scope="${SCOPE}" ;; esac
    fi

    if   [[ -f "${scoped}"  ]]; then stop_script="${scoped}"
    elif [[ -f "${generic}" ]]; then stop_script="${generic}"
    else
        echo "[INFO] No ${db} workload stop script for scope ${effective_scope}"
        return 0
    fi

    echo "[INFO] Stopping ${db} workload (${effective_scope}) via ${stop_script#${root}/} before destroy..."
    if ! SCOPE="${effective_scope}" bash "${stop_script}"; then
        echo "[FAIL] ${db} workload stop failed; aborting destroy so nothing is left orphaned"
        return 1
    fi
}
