#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

STATE_DIR="${ROOT_DIR}/runtime/assessments/mongodb/state"

mkdir -p "${STATE_DIR}"

state_set() {

    local key="${1:?key required}"
    local value="${2:?value required}"

    local tmp="${STATE_DIR}/${key}.tmp"

    printf "%s\n" "${value}" > "${tmp}"

    mv "${tmp}" "${STATE_DIR}/${key}"
}

state_get() {

    local key="${1:?key required}"

    local file="${STATE_DIR}/${key}"

    if [ ! -f "${file}" ]
    then
        echo "ERROR: missing state file ${file}" >&2
        exit 1
    fi

    cat "${file}"
}
