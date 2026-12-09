#!/usr/bin/env bash
# Static checks for the supported macOS Lima bootstrap. Do not execute the
# installer here: it may install Homebrew packages and create a VM.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

bash -n scripts/install/install_prereqs_macos.sh
bash -n scripts/install/macos_lima.sh
bash -n setup/setup.sh
bash -n scripts/install/sap_media_offer.sh

if grep -Eiq '^[[:space:]]*[^#].*(Docker Desktop|minikube)' scripts/install/install_prereqs_macos.sh; then
    echo '[FAIL] macOS host installer still references Docker Desktop or Minikube.' >&2
    exit 1
fi

grep -q 'macos_lima.sh' setup/setup.sh || {
    echo '[FAIL] setup/setup.sh does not delegate macOS to the Lima bootstrap.' >&2
    exit 1
}
grep -Fq '.mounts=[]' scripts/install/macos_lima.sh || {
    echo '[FAIL] Lima bootstrap does not disable host filesystem mounts.' >&2
    exit 1
}
grep -Fq '.containerd.system=false' scripts/install/macos_lima.sh || {
    echo '[FAIL] Lima bootstrap does not disable Lima system containerd.' >&2
    exit 1
}
grep -Fq '.containerd.user=false' scripts/install/macos_lima.sh || {
    echo '[FAIL] Lima bootstrap does not disable Lima user containerd.' >&2
    exit 1
}
grep -Fq 'template:ubuntu-' scripts/install/macos_lima.sh || {
    echo '[FAIL] Lima bootstrap does not use the current template syntax.' >&2
    exit 1
}

grep -Fq -- "--exclude='./software'" scripts/install/macos_lima.sh || {   # runshore-sap-media-v1
    echo '[FAIL] Lima bootstrap would copy software/ (SAP media) in the source package.' >&2
    exit 1
}
grep -Fq 'sap_media_offer.sh" "lima:' scripts/install/macos_lima.sh || {
    echo '[FAIL] Lima bootstrap does not offer the SAP ASE installer step.' >&2
    exit 1
}
grep -Fq 'scripts/install/sap_media_offer.sh"' setup/setup.sh && grep -Fq 'bash "$SAP_OFFER" local' setup/setup.sh || {
    echo '[FAIL] Linux/WSL setup does not offer the SAP ASE installer step.' >&2
    exit 1
}
[[ -s setup/messages/sap_ase.txt ]] || {
    echo '[FAIL] setup/messages/sap_ase.txt (the SAP ASE wizard text) is missing.' >&2
    exit 1
}

echo '[PASS] macOS Lima bootstrap syntax and static policy checks.'
