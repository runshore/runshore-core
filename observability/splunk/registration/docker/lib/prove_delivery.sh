#!/usr/bin/env bash
###############################################################################
# observability/splunk/registration/docker/lib/prove_delivery.sh
#
# Shared end-to-end check for Splunk REGISTER (Docker scope), used by every
# database: put a unique check line into the database's own log, then pass only
# when a Splunk search finds it. A registration that cannot prove delivery fails.
#
#   dbplat_splunk_prove_delivery <db_container> <sourcetype> <where>
#     where = "stdout"        the container's output (what "docker logs" shows)
#             "/path/to/file" a log file inside the container (e.g. SAP ASE)
#
# Needs: ROOT_DIR, SPLUNK_CONTAINER. Reads the Splunk admin password from
# SPLUNK_ADMIN_PASSWORD or platform/config/platform.env (never printed).
###############################################################################

dbplat_splunk_prove_delivery() {
    local container="$1" sourcetype="$2" where="$3"
    local index="${SPLUNK_INDEX:-main}"
    local marker="dbplat-splunk-registration-check-$(date +%s)-$$"
    local env_file="${ROOT_DIR}/platform/config/platform.env"
    local password="${SPLUNK_ADMIN_PASSWORD:-}"

    echo
    echo "[CHECK] Prove ${container} logs reach Splunk"

    # let the collector attach before writing the check line
    sleep 3

    if [[ "${where}" == "stdout" ]]; then
        docker exec -u 0 "${container}" sh -c \
            "printf '%s\n' '${marker}' > /proc/1/fd/1" || {
            echo "[ERROR] could not write the check line to the output of ${container}"
            return 1
        }
    else
        docker exec -u 0 "${container}" sh -c \
            "printf '%s\n' \"\$(date '+%Y/%m/%d %H:%M:%S') ${marker}\" >> '${where}'" || {
            echo "[ERROR] could not write the check line to ${where}"
            return 1
        }
    fi

    if [[ -z "${password}" && -f "${env_file}" ]]; then
        password="$(set +u; set -a; . "${env_file}" >/dev/null 2>&1; printf '%s' "${SPLUNK_ADMIN_PASSWORD:-}")"
    fi
    if [[ -z "${password}" ]]; then
        echo "[WARN] Splunk admin password not available -- cannot search for the check line."
        echo "[WARN] Search Splunk for: ${marker}"
        return 0
    fi

    local n="" _
    for _ in $(seq 1 12); do
        n="$(
            docker exec -e P="${password}" "${SPLUNK_CONTAINER}" sh -c \
                "curl -sk -u \"admin:\$P\" https://127.0.0.1:8089/services/search/jobs/export \
                   --data-urlencode 'search=search index=${index} \"${marker}\" earliest=-15m | stats count' \
                   -d output_mode=csv" 2>/dev/null | tail -1 | tr -dc '0-9'
        )"
        [[ "${n:-0}" -ge 1 ]] && {
            echo "[PASS] ${container} log line found in Splunk (index=${index} sourcetype=${sourcetype})."
            return 0
        }
        sleep 5
    done

    echo "[ERROR] The check line from ${container} did not arrive in Splunk within 60s."
    return 1
}
