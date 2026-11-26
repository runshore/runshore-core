#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# CONFIGURATION
###############################################################################

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

INVENTORY_ROOT="${ROOT_DIR}/inventories/dev"

ACTIVE_INVENTORY="${ROOT_DIR}/inventories/hosts.ini"

###############################################################################
# DISCOVER INVENTORIES
###############################################################################

mapfile -t INVENTORIES < <(

    find "${INVENTORY_ROOT}" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        -exec basename {} \; \
        | sort

)

###############################################################################
# SHOW AVAILABLE INVENTORIES
###############################################################################

show_inventories() {

    echo
    echo "Available inventories"
    echo "====================="
    echo

    printf '  %s\n' "${INVENTORIES[@]}"

    echo
}

###############################################################################
# NO ARGUMENT PROVIDED
###############################################################################

if [[ $# -eq 0 ]]; then

    show_inventories

    echo "Usage:"
    echo
    echo "  $(basename "$0") <inventory>"
    echo

    exit 1

fi

###############################################################################
# VALIDATE REQUESTED INVENTORY
###############################################################################

INVENTORY_NAME="$1"

SOURCE_FILE="${INVENTORY_ROOT}/${INVENTORY_NAME}/hosts.ini"

if [[ ! -f "${SOURCE_FILE}" ]]; then

    echo
    echo "[ERROR] Inventory not found:"
    echo "${INVENTORY_NAME}"

    show_inventories

    exit 1

fi

###############################################################################
# ACTIVATE INVENTORY
###############################################################################

ln -sfn "${SOURCE_FILE}" "${ACTIVE_INVENTORY}"

###############################################################################
# CONFIRMATION
###############################################################################

echo
echo "[INFO] Active inventory set"
echo

echo "Inventory : ${INVENTORY_NAME}"
echo "Source    : ${SOURCE_FILE}"
echo "Target    : ${ACTIVE_INVENTORY}"
echo

ls -l "${ACTIVE_INVENTORY}"

echo

