#!/usr/bin/env bash

# Require an executable to be discoverable on PATH.
# This helper intentionally exits the calling shell on failure, preserving
# the existing contract used by scripts that source this library.
require_command() {
    command -v "$1" >/dev/null || {
        echo "Missing: $1"
        exit 1
    }
}
