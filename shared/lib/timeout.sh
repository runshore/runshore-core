#!/usr/bin/env bash

if command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_CMD="gtimeout"
elif command -v timeout >/dev/null 2>&1; then
    TIMEOUT_CMD="timeout"
else
    echo "[ERROR] Neither timeout nor gtimeout found"
    echo "[INFO] macOS: brew install coreutils"
    exit 1
fi
