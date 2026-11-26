#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Platform Orchestration Next
#
# Repository Bootstrap
#
# Creates the repository skeleton.
#
# Safe to execute multiple times.
#
################################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${REPO_ROOT}"

echo
echo "============================================================"
echo " Platform Orchestration Next Repository Bootstrap"
echo "============================================================"
echo

create_dir() {
    local dir="$1"

    mkdir -p "${dir}"

    if [[ ! -f "${dir}/.gitkeep" ]]; then
        touch "${dir}/.gitkeep"
    fi

    echo "  ✓ ${dir}"
}

################################################################################
# Database Modules
################################################################################

echo
echo "Creating database modules..."
echo

create_dir db

for database in \
    postgres \
    mysql \
    mongodb \
    sybase
do
    create_dir "db/${database}"
done

################################################################################
# Platform
################################################################################

echo
echo "Creating platform..."
echo

create_dir platform

################################################################################
# Local Platforms
################################################################################

create_dir platform/local
create_dir platform/local/docker
create_dir platform/local/kubernetes

################################################################################
# Cloud Providers
################################################################################

create_dir platform/provider

for provider in \
    aws \
    azure \
    gcp \
    oracle
do
    create_dir "platform/provider/${provider}"
done

################################################################################
# Infrastructure
################################################################################

create_dir platform/infrastructure

for component in \
    terraform \
    ansible \
    helm
do
    create_dir "platform/infrastructure/${component}"
done

################################################################################
# Observability
################################################################################

create_dir platform/observability

for tool in \
    pmm \
    newrelic \
    splunk
do
    create_dir "platform/observability/${tool}"
done

################################################################################
# Capabilities
################################################################################

create_dir platform/capabilities
create_dir platform/capabilities/databases
create_dir platform/capabilities/cloud
create_dir platform/capabilities/observability
create_dir platform/capabilities/ai

################################################################################
# Configuration
################################################################################

create_dir platform/config

touch platform/config/platform.env
touch platform/config/local.env

################################################################################
# Runtime
################################################################################

create_dir platform/runtime

################################################################################
# Libraries
################################################################################

create_dir platform/lib

################################################################################
# Shared
################################################################################

create_dir platform/shared

################################################################################
# Logs
################################################################################

create_dir platform/logs

################################################################################
# Existing Top-Level Components
################################################################################

create_dir shared
create_dir ui
create_dir docs
create_dir scripts

################################################################################

echo
echo "============================================================"
echo " Repository bootstrap complete"
echo "============================================================"
echo

tree -L 3 db platform
