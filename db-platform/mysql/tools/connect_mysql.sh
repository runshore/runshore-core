#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

source "${ROOT_DIR}/shared/env/mysql.env"

kubectl exec -it \
-n "${MYSQL_NAMESPACE}" \
pxc-db-pxc-0 \
-- mysql -uroot -p
