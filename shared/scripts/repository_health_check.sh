#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

cd "${ROOT_DIR}"

echo
echo "=================================================="
echo " DATABASE PLATFORM REPOSITORY HEALTH CHECK"
echo "=================================================="
echo

###############################################################################
# DUPLICATE TREES
###############################################################################

echo "[CHECK] Duplicate repository trees"
echo

find db-platform -maxdepth 2 -type d | sort | \
awk '
{
    if ($0 ~ /db-platform\/db-platform$/)
        print "  DUPLICATE : " $0
}
'

echo

###############################################################################
# EDITOR ARTIFACTS
###############################################################################

echo "[CHECK] Editor artefacts"
echo

find . \
    \( \
        -name "*.bak" -o \
        -name "*.orig" -o \
        -name "*.rej" -o \
        -name "*.swp" -o \
        -name "*.swo" -o \
        -name "*~" -o \
        -name "*.tmp" -o \
        -name "*.vi" \
    \) \
    -print | sort

echo

###############################################################################
# STRANGE FILENAMES
###############################################################################

echo "[CHECK] Suspicious filenames"
echo

find . \
    \( \
        -name "--*" -o \
        -name "-H" -o \
        -name "-d" -o \
        -name "-X" \
    \) \
    -print | sort

echo

###############################################################################
# RUNTIME CONTENT TRACKED BY GIT
###############################################################################

echo "[CHECK] Runtime content tracked by Git"
echo

git ls-files | grep "/runtime/" || true

echo

###############################################################################
# MINIO METADATA
###############################################################################

echo "[CHECK] MinIO metadata tracked"
echo

git ls-files | grep ".minio.sys" || true

echo

###############################################################################
# MONGOSH LOGS
###############################################################################

echo "[CHECK] MongoDB shell logs tracked"
echo

git ls-files | grep ".mongodb/mongosh" || true

echo

###############################################################################
# GIT STATUS
###############################################################################

echo "[CHECK] Repository status"
echo

git status --short

echo

###############################################################################
# SUMMARY
###############################################################################

echo "=================================================="
echo " HEALTH CHECK COMPLETE"
echo "=================================================="
echo
