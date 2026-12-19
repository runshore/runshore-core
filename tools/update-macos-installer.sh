#!/usr/bin/env bash
# Retired generator guard. This script previously regenerated a native-macOS
# Docker Desktop / Minikube installer and could undo the Lima + K3s migration.
set -Eeuo pipefail
cat <<'MSG'
[STOP] The legacy macOS installer generator has been retired.
       Do not regenerate scripts/install/install_prereqs_macos.sh from the old
       Docker Desktop / Minikube template.

The supported macOS path is:

    bash setup/setup.sh

The common setup entry point installs/reuses Lima on the Mac and executes the
shared Linux installer inside an isolated Ubuntu 24.04 guest with K3s/containerd.
MSG
exit 1
