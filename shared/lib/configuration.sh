#!/usr/bin/env bash

# Load a caller-selected environment file into the current shell.
# The caller remains responsible for validating the file's trust and contents.
load_env() {
    local env_file="${1:-}"

    [[ -n "$env_file" && -f "$env_file" ]] && . "$env_file"
}
