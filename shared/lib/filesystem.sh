#!/usr/bin/env bash

# Ensure a directory exists. Existing directories are left unchanged.
ensure_dir() {
    mkdir -p "$1"
}

# Ensure a file exists without truncating an existing file.
ensure_file() {
    touch "$1"
}
