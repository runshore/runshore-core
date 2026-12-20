#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
WORK="${1:-$HOME/runshore-support-bundle-${STAMP}}"
ARCHIVE="${WORK}.tar.gz"

if [[ -e "$WORK" || -e "$ARCHIVE" ]]; then
  echo "ERROR: output already exists: $WORK or $ARCHIVE" >&2
  exit 2
fi

mkdir -m 0700 -p "$WORK"

run_tool() {
  local tool="$1"
  local target="$2"
  if [[ -x "${SCRIPT_DIR}/${tool}" ]]; then
    echo "[RUN] ${tool}"
    if ! bash "${SCRIPT_DIR}/${tool}" "${target}"; then
      echo "[WARN] ${tool} returned non-zero; continuing bundle collection."
    fi
  else
    echo "[WARN] missing script: ${SCRIPT_DIR}/${tool}"
  fi
}

{
  echo "RunShore customer support bundle"
  echo "Collected UTC: $(date -u)"
  echo "Host: $(hostname)"
  echo
  echo "Review all files before sharing. Reports may contain infrastructure names,"
  echo "addresses, cluster names, resource identifiers and workload metadata."
  echo "No Kubernetes Secrets or secret data are intentionally collected."
} > "${WORK}/BUNDLE-README.txt"
chmod 0600 "${WORK}/BUNDLE-README.txt"

run_tool runshore-host-health.sh "${WORK}/host"
run_tool runshore-k8s-health.sh "${WORK}/kubernetes"
run_tool runshore-stack-status.sh "${WORK}/stack"
run_tool runshore-db-health.sh "${WORK}/databases"
run_tool runshore-storage-health.sh "${WORK}/storage"

tar -czf "$ARCHIVE" -C "$(dirname "$WORK")" "$(basename "$WORK")"
chmod 0600 "$ARCHIVE"

echo
echo "Support bundle created: $ARCHIVE"
echo "Review its contents before sending it to RunShore support."
