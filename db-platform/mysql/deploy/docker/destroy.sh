#!/usr/bin/env bash

set -Eeuo pipefail

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" mysql docker || exit 1

CONTAINER_NAME="mysql-assessment"

echo
echo "=================================================="
echo " MYSQL DESTROY"
echo "=================================================="
echo

if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"
then

    echo "Container found"
    echo

    docker rm -f -v "${CONTAINER_NAME}"

    echo
    echo "MYSQL DESTROYED"
    echo

else

    echo "Container already absent"
    echo
    echo "MYSQL ALREADY DESTROYED"
    echo

fi

exit 0
