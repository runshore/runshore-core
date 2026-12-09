#!/usr/bin/env bash
###############################################################################
# scripts/install/sybase_prereqs.sh   (runshore-sap-media-v1)
# Linux / WSL 2 / the macOS Lima VM: install Podman -- only when Sybase will be built here.
# Run by setup/setup.sh after the SAP ASE installer question. Podman is installed when
#   - an SAP ASE installer is staged (scripts/install/sap_media.sh resolve: found), and
#   - no running Docker can build the image instead, and
#   - Podman is not there yet.
# Customers who skip Sybase get no Podman. Never stops setup: a failure is reported as RS-SAP-009
# with its cause and what to do.
#   sybase_prereqs.sh [REPO]
# RUNSHORE_INSTALLER overrides the installer (tests).
###############################################################################
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${1:-$DIR/../..}"
INSTALLER="${RUNSHORE_INSTALLER:-$DIR/install_prereqs_linux.sh}"
LOG="${HOME}/dbplat-install.log"
say() { printf '  %s\n' "$*"; }

echo
echo " Sybase image build tool (Podman)"
res="$(bash "$DIR/sap_media.sh" resolve "$REPO" 2>/dev/null || true)"
if ! printf '%s\n' "$res" | grep -qx 'status=found'; then
    say "- not needed: no SAP ASE installer is staged (Sybase skipped). Nothing installed."
    exit 0
fi
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    say "✓ not needed: Docker is running and builds the Sybase image."
    exit 0
fi
if command -v podman >/dev/null 2>&1; then
    say "✓ Podman is already installed."
    exit 0
fi
say "Installing Podman: needed once, to build the Sybase image from your SAP installer..."
if bash "$INSTALLER" --only sybase && command -v podman >/dev/null 2>&1; then
    say "✓ Podman installed."
    exit 0
fi
say "[RS-SAP-009] Podman could not be installed, so the Sybase image cannot be built yet."
say "  Cause: see the end of $LOG"
say "  Action: check this machine can reach the Ubuntu package mirrors, then run: sudo apt-get install -y podman"
say "          (or run setup again). Everything else is installed and works without it."
say "  See docs/customer/TROUBLESHOOTING.md, section RS-SAP-009."
exit 0
