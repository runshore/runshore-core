#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ACTIVE_LINK="${ROOT_DIR}/inventories/hosts.ini"

if [[ ! -L "${ACTIVE_LINK}" ]]; then

    echo
    echo "[INFO] No active inventory selected"
    echo

    exit 0

fi

TARGET="$(readlink "${ACTIVE_LINK}")"

echo
echo "=================================================="
echo " ACTIVE ANSIBLE INVENTORY"
echo "=================================================="
echo

echo "Link   : ${ACTIVE_LINK}"
echo "Target : ${TARGET}"

echo

echo "Inventory Contents"
echo "------------------"

cat "${ACTIVE_LINK}"

echo

