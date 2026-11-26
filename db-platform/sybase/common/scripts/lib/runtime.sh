#!/usr/bin/env bash

create_runtime_dir() {

    local runtime_dir="$1"

    mkdir -p "${runtime_dir}"

    echo "[INFO] Runtime directory ready: ${runtime_dir}"
}

