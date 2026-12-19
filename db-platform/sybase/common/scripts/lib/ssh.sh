#!/usr/bin/env bash

validate_ssh_connectivity() {

    local host="$1"

    ssh \
        -o BatchMode=yes \
        -o ConnectTimeout=5 \
        "${host}" \
        "hostname" >/dev/null 2>&1

    if [[ $? -ne 0 ]]; then
        echo "[ERROR] SSH connectivity failed: ${host}"
        return 1
    fi

    echo "[INFO] SSH connectivity validated: ${host}"
}

