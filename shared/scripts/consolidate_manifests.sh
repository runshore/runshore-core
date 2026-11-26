#!/usr/bin/env bash

set -Eeuo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

cd "${REPO_ROOT}"

echo
echo "========================================="
echo " CONSOLIDATE MANIFESTS"
echo "========================================="
echo

mkdir -p database/mysql/manifests

if [[ -d manifests/mysql ]]; then

    rsync -av \
      manifests/mysql/ \
      database/mysql/manifests/

fi

echo
echo "[DONE]"
echo

