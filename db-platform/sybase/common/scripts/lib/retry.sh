#!/usr/bin/env bash

retry_command() {

    local retries="$1"
    shift

    local count=0

    until "$@"; do

        count=$((count + 1))

        if [[ "${count}" -ge "${retries}" ]]; then
            echo "[ERROR] Command failed after ${retries} attempts"
            return 1
        fi

        echo "[WARN] Retry ${count}/${retries}..."

        sleep 5
    done
}

