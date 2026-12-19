#!/usr/bin/env bash

wait_for_ssh() {

    local host="$1"
    local user="$2"
    local key="$3"

    until ssh \
        -o StrictHostKeyChecking=no \
        -o ConnectTimeout=5 \
        -i "$key" \
        "$user@$host" "echo ok" >/dev/null 2>&1
    do
        echo "[INFO] Waiting for SSH on $host"
        sleep 10
    done

    echo "[OK] SSH available on $host"
}
