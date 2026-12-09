#!/usr/bin/env bash
###############################################################################
# scripts/install/sap_status.sh   (runshore-sap-guidance-v1)
# What a customer must supply for Sybase (SAP ASE) -- shown at the end of setup. Checks only;
# changes nothing. RunShore never supplies SAP software: the customer downloads it with their own
# SAP licence from the SAP Software Download Center (https://support.sap.com/software.html).
#   - SAP ASE installer (ASE_Suite.linuxamd64.tgz): needed once, to build the Sybase image
#   - a build engine for that image: Docker (running) or Podman
#   - SAP jConnect 16.1+ (jconn42.jar): for the Customer Orders app; comes with ASE / Open Client
###############################################################################
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
row() { printf '  %s %-22s %s\n' "$1" "$2" "$3"; }

printf '\n SAP ASE (Sybase) -- only needed if you will use Sybase\n'
printf '  RunShore does not supply SAP software. Download it with your SAP licence from the\n'
printf '  SAP Software Download Center: https://support.sap.com/software.html\n'

# The installer, or an image already built from it
media="$(sed -n 's/^SYBASE_ASE_MEDIA=//p' "$ROOT/shared/secrets/runtime/secrets.env" 2>/dev/null | tail -n 1)"
[[ "$media" == "~/"* ]] && media="$HOME/${media#\~/}"
[[ -n "$media" ]] || media="$ROOT/software/sybase/media"
if [[ -f "$media" || -f "$media/ASE_Suite.linuxamd64.tgz" ]]; then
    row "✓" "ASE installer" "found: $media"
elif [[ -s "$ROOT/software/sybase/images/sybase-ase-installed.tar" ]]; then
    row "✓" "ASE installer" "not needed now: the Sybase image is already built (software/sybase/images)"
else
    row "-" "ASE installer" "not set: save ASE_Suite.linuxamd64.tgz and set \"SAP ASE Installer Folder\" in ADMIN"
fi

# Something to build the image with
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    row "✓" "Image build engine" "Docker"
elif command -v podman >/dev/null 2>&1; then
    row "✓" "Image build engine" "Podman"
elif [[ "$(uname -s)" == Linux ]]; then
    row "-" "Image build engine" "none: sudo apt-get install -y podman (needed once, to build the Sybase image)"
else
    row "-" "Image build engine" "Docker is not running (needed once, to build the Sybase image)"
fi

# jConnect (this machine only: no cluster lookup during setup)
if jar="$(FIND_JCONNECT_NO_CLUSTER=1 bash "$ROOT/apps/sybase-java/find_jconnect.sh" 2>/dev/null)"; then
    row "✓" "SAP jConnect 16.1+" "found: ${jar#$ROOT/}"
else
    row "-" "SAP jConnect 16.1+" "not yet: taken from your ASE automatically once Sybase is deployed"
fi
exit 0
