#!/usr/bin/env bash
# scripts/lib/minio_credentials.sh
# MinIO (backup storage) credentials are owned by the platform: a random
# password per install, never shown, never in git. Creates
# shared/env/minio.env from shared/env/minio.env.example on first use (same
# __GENERATE__ rule as ensure_config_files) and exports the values.
# Usage: source scripts/lib/minio_credentials.sh && dbplat_minio_credentials "<repo root>"
# marker: dbplat-minio-credentials v1

dbplat_minio_credentials() {
    local root="$1"
    local env="${root}/shared/env/minio.env"
    local ex="${root}/shared/env/minio.env.example"
    local line
    if [ ! -f "${env}" ]; then
        [ -f "${ex}" ] || { echo "[ERROR] ${ex} not found"; return 1; }
        (
            umask 077
            while IFS= read -r line || [ -n "${line}" ]; do
                while [[ "${line}" == *__GENERATE__* ]]; do
                    line="${line/__GENERATE__/$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')}"
                done
                printf '%s\n' "${line}"
            done < "${ex}" > "${env}"
        ) || return 1
    fi
    set -a
    . "${env}"
    set +a
    [ -n "${MINIO_ROOT_USER:-}" ] && [ -n "${MINIO_ROOT_PASSWORD:-}" ] \
        || { echo "[ERROR] MinIO credentials missing in ${env}"; return 1; }
    # names used by the MongoDB Docker deploy
    MINIO_USER="${MINIO_ROOT_USER}"
    MINIO_PASSWORD="${MINIO_ROOT_PASSWORD}"
    export MINIO_USER MINIO_PASSWORD
}
