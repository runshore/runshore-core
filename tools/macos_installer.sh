#!/usr/bin/env bash
# Retired: the previous native-macOS installer installed Docker Desktop and Minikube.
# RunShore now runs on macOS inside an isolated Ubuntu Lima VM using K3s/containerd.
set -Eeuo pipefail
cat <<'MSG'
[INFO] The legacy native-macOS installer is retired.
       It must not regenerate or install the old Docker Desktop / Minikube stack.

Use the supported customer entry point from the RunShore release directory:

    bash setup/setup.sh

This installs Lima on macOS (Homebrew required), creates/reuses the isolated
Ubuntu guest, then runs the shared Linux installer inside that guest.
MSG
exit 0
