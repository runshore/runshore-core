#!/usr/bin/env bash

set -euo pipefail

KEY_PATH="$HOME/.ssh/platform-key"

if [[ ! -f "$KEY_PATH" ]]; then

    ssh-keygen \
        -t rsa \
        -b 4096 \
        -N "" \
        -f "$KEY_PATH"

fi

chmod 600 "$KEY_PATH"

echo "[OK] SSH key ready"
