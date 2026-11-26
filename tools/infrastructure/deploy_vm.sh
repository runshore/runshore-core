#!/usr/bin/env bash

set -Eeuo pipefail

CONFIG_FILE="${1:?vm definition required}"

source "${CONFIG_FILE}"

echo
echo "=================================================="
echo " VM DEPLOYMENT REQUEST"
echo "=================================================="
echo "VM Name      : ${VM_NAME}"
echo "Base Image   : ${BASE_IMAGE}"
echo "CPU          : ${CPU}"
echo "Memory       : ${MEMORY_MB}"
echo "Disk         : ${DISK_GB}G"
echo "Hostname     : ${HOSTNAME}"
echo "IP Address   : ${IP_ADDRESS}"
echo

echo
echo "NEXT ACTION"
echo "-----------"
echo "Create UTM VM using:"
echo
echo "Name      : ${VM_NAME}"
echo "Disk      : ${BASE_IMAGE}"
echo "CPU       : ${CPU}"
echo "Memory    : ${MEMORY_MB}"
echo
echo "After first boot:"
echo "  hostnamectl set-hostname ${HOSTNAME}"
echo
echo "Validation:"
echo "  hostnamectl"
echo "  ip addr"
echo "  free -h"
echo
