#!/usr/bin/env bash
require_command(){ command -v "$1" >/dev/null || { echo "Missing: $1"; exit 1; }; }
