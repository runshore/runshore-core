#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

echo
echo "[INFO] Initializing Replica Set..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase admin \
--quiet \
--eval "
try {
    rs.status();
} catch(e) {
    rs.initiate({
        _id: '${MONGODB_REPLICA_SET}',
        members: [
            { _id: 0, host: '${MONGODB_CONTAINER}:27017' }
        ]
    });
}
"

echo "[INFO] Waiting for PRIMARY..."

for i in $(seq 1 60)
do
    STATE=$(docker exec "${MONGODB_CONTAINER}" \
        mongosh \
        -u "${MONGODB_USER}" \
        -p "${MONGODB_PASSWORD}" \
        --authenticationDatabase admin \
        --quiet \
        --eval 'try{rs.status().myState}catch(e){0}')

    [ "${STATE}" = "1" ] && break

    sleep 2
done

[ "${STATE}" = "1" ] || {
    echo "[FAIL] Replica Set failed"
    exit 1
}

echo "[PASS] PRIMARY elected"
