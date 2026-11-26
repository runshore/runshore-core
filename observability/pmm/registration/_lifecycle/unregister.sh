#!/usr/bin/env bash

set -Eeuo pipefail

DATABASE="${1:?database required}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGISTRATION_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ -x "${REGISTRATION_DIR}/${DATABASE}/unregister.sh" ]]; then
    bash "${REGISTRATION_DIR}/${DATABASE}/unregister.sh"
else
    echo "[INFO] ${DATABASE} unregister not implemented."
fi

echo
echo "=================================================="
echo " PMM ${DATABASE^^} UNREGISTER COMPLETE"
echo "=================================================="
echo
