#!/usr/bin/env bash

set -Eeuo pipefail

DATABASE="${1:?database required}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGISTRATION_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

bash "${REGISTRATION_DIR}/client/register.sh"
bash "${REGISTRATION_DIR}/client/validate.sh"

bash "${REGISTRATION_DIR}/${DATABASE}/register.sh"
bash "${REGISTRATION_DIR}/${DATABASE}/validate.sh"

echo
echo "=================================================="
echo " PMM ${DATABASE^^} REGISTRATION COMPLETE"
echo "=================================================="
echo
