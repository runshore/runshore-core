#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"
source "${SCRIPT_DIR}/runtime.env"
source "${ROOT_DIR}/shared/lib/docker_network.sh"
ensure_assessment_network
docker rm -f postgres-assessment >/dev/null 2>&1 || true
docker run -d \
--name postgres-assessment \
--hostname postgres-assessment \
--network assessment-net \
-e POSTGRES_PASSWORD=postgres \
-e POSTGRES_DB=assessmentdb \
-p 5432:5432 \
postgres:17 \
-c shared_preload_libraries=pg_stat_statements

echo
echo "[INFO] Waiting for PostgreSQL to accept connections..."
until docker exec postgres-assessment pg_isready -U postgres >/dev/null 2>&1
do
    sleep 1
done

echo "[INFO] Enabling pg_stat_statements extension..."
# pg_isready alone isn't sufficient here — the official postgres image does
# a two-phase startup (brief init-only start, shutdown, real start), and
# pg_isready can report success during the FIRST phase, right before the
# socket briefly disappears during the restart. Retrying the actual psql
# command survives that window instead of racing it once and failing.
for attempt in $(seq 1 15); do
    if docker exec postgres-assessment \
        psql -U postgres -d assessmentdb \
        -c "CREATE EXTENSION IF NOT EXISTS pg_stat_statements;" 2>/dev/null
    then
        break
    fi
    if [[ "$attempt" -eq 15 ]]; then
        echo "[ERROR] Could not enable pg_stat_statements after 15 attempts." >&2
        exit 1
    fi
    sleep 1
done

# Don't just trust the CREATE EXTENSION call succeeded — actually check.
EXT_CHECK="$(docker exec postgres-assessment \
    psql -U postgres -d assessmentdb -tAc \
    "SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements';" 2>/dev/null || true)"

if [[ "$EXT_CHECK" == "1" ]]; then
    echo "[OK] pg_stat_statements confirmed enabled."
else
    echo "[ERROR] pg_stat_statements was NOT found after attempting to enable it." >&2
    exit 1
fi

echo
echo "=================================================="
echo " POSTGRES DEPLOYED"
echo "=================================================="
echo
