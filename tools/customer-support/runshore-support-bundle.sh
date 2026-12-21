#!/usr/bin/env bash
# runshore-support-bundle.sh
#
# WHAT IT DOES
#   Runs the other five diagnostic scripts in this folder, then packs all their
#   reports into one compressed file to send to RunShore support.
#
# WHEN TO RUN IT
#   When RunShore support asks for a support bundle.
#
# HOW TO RUN IT
#   bash runshore-support-bundle.sh [output-folder]
#   Without an output folder, a new one is created in your home folder. The
#   folder must not already exist. The bundle is saved next to it as a .tar.gz.
#
# BEFORE YOU SEND IT
#   Open the reports and read them. They can contain cluster names, resource
#   identifiers and workload details. No Kubernetes Secrets are collected.
set -Eeuo pipefail

# Files and folders created below are readable by the current user only.
umask 077

# The folder this script lives in; the other scripts are expected beside it.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
WORK="${1:-$HOME/runshore-support-bundle-${STAMP}}"
ARCHIVE="${WORK}.tar.gz"

# Never overwrite an earlier bundle.
if [[ -e "$WORK" || -e "$ARCHIVE" ]]; then
  echo "ERROR: output already exists: $WORK or $ARCHIVE. Choose a new folder name: bash $0 /path/to/new-folder" >&2
  exit 2
fi

mkdir -m 0700 -p "$WORK"

# Runs one diagnostic script and saves its report under the given folder. If it
# fails or is missing, the bundle continues with the other scripts.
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

# A short note inside the bundle that tells the reader to check it before sharing.
{
  echo "RunShore customer support bundle"
  echo "Collected UTC: $(date -u)"
  echo "Host: $(hostname)"
  echo
  echo "Review all files before sharing. Reports may contain infrastructure names,"
  echo "namespace names, resource identifiers and workload metadata. IP addresses and"
  echo "the cluster context name are masked in the Kubernetes reports."
  echo "No Kubernetes Secrets or secret data are intentionally collected."
} > "${WORK}/BUNDLE-README.txt"
chmod 0600 "${WORK}/BUNDLE-README.txt"

# The five reports, each in its own sub-folder.
run_tool runshore-host-health.sh "${WORK}/host"
run_tool runshore-k8s-health.sh "${WORK}/kubernetes"
run_tool runshore-stack-status.sh "${WORK}/stack"
run_tool runshore-db-health.sh "${WORK}/databases"
run_tool runshore-storage-health.sh "${WORK}/storage"

# Pack everything into one private archive.
tar -czf "$ARCHIVE" -C "$(dirname "$WORK")" "$(basename "$WORK")"
chmod 0600 "$ARCHIVE"

echo
echo "Support bundle created: $ARCHIVE"
echo "Review its contents before sending it to RunShore support."
