#!/usr/bin/env bash

set -Eeuo pipefail

SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"

COLLECTOR_CONTAINERS=(
  "postgres-splunk-collector"
  "mysql-splunk-collector"
  "mongodb-splunk-collector"
  "mongodb-splunk-otel"
  "sybase-splunk-collector"
)

echo
echo "=================================================="
echo " SPLUNK DESTROY — PRE-FLIGHT"
echo "=================================================="
echo

registered_collectors=()

for collector in "${COLLECTOR_CONTAINERS[@]}"; do
  if docker ps --format '{{.Names}}' | grep -Fxq "${collector}"; then
    registered_collectors+=("${collector}")
  fi
done

if (( ${#registered_collectors[@]} > 0 )); then
  echo "ERROR: Splunk cannot be destroyed while database collectors are registered."
  echo
  echo "Active collectors:"
  printf '  - %s\n' "${registered_collectors[@]}"
  echo
  echo "Unregister the affected databases first, then run destroy again."
  echo
  exit 1
fi

echo "PASS: No active database Splunk collectors detected."
echo

# dbplat-splunk-docker: stop the workload feed first
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/observability/splunk/lib/workload_feed.sh" stop || true

if docker container inspect "${SPLUNK_CONTAINER}" >/dev/null 2>&1; then
  echo "Removing Splunk container: ${SPLUNK_CONTAINER}"
  docker rm -f -v "${SPLUNK_CONTAINER}" >/dev/null
  echo "PASS: Splunk container removed."
else
  echo "PASS: Splunk container already absent."
fi

echo
echo "=================================================="
echo " SPLUNK DESTROY COMPLETE"
echo "=================================================="
echo
