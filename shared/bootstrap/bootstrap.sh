#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Platform Bootstrap
#
################################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${SCRIPT_DIR}/locator.sh"

export REPO_ROOT
REPO_ROOT="$(bootstrap_find_repo_root "${SCRIPT_DIR}")"

source "${SCRIPT_DIR}/kernel.sh"
source "${SCRIPT_DIR}/logging.sh"
source "${SCRIPT_DIR}/runtime.sh"

source "${SCRIPT_DIR}/kernel.sh"
source "${SCRIPT_DIR}/logging.sh"
source "${SCRIPT_DIR}/runtime.sh"

source "${REPO_ROOT}/shared/contracts/commands.env"
source "${REPO_ROOT}/shared/contracts/directories.env"
