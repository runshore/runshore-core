#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "======================================"
echo " POSTGRESQL TELEMETRY DEPLOYMENT"
echo "======================================"
echo
echo "[STEP 1] Create PostgreSQL integration config"
echo
bash "${SCRIPT_DIR}/create_postgres_nr_config.sh"
echo
echo "[STEP 2] Refresh New Relic agents"
echo
# patch_nr_daemonset.sh and restart_nr.sh were deliberately removed from
# this chain, not just skipped by accident. patch_nr_daemonset.sh writes
# hardcoded fake values (HOSTNAME: my-db-pg-primary..., PASSWORD:
# nr_password) into the SAME ConfigMap key Step 1 just correctly populated
# from a real secret — running it here would silently clobber a working
# config with broken values, with no error to show for it. restart_nr.sh
# is pure redundancy — Step 1 already does its own rollout restart + wait
# internally. Confirmed by reading all four scripts directly, not assumed.
bash "${SCRIPT_DIR}/refresh_newrelic_agents.sh"
echo
echo "======================================"
echo " POSTGRESQL TELEMETRY READY"
echo "======================================"
