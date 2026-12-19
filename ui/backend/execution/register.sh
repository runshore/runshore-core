#!/usr/bin/env bash
set -Eeuo pipefail
ID="exec-$(date +%Y%m%d-%H%M%S)"
DIR="$PWD/runtime/executions/$ID"
mkdir -p "$DIR"
echo "$ID" > "$PWD/runtime/current_execution"
echo "EXECUTION_ID=$ID" > "$DIR/state.env"
echo "$ID"
