#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

BASE_IMAGE="${HOME}/infrastructure/images/base/Rocky-9-GenericCloud.latest.x86_64.qcow2"

echo
echo "=================================================="
echo " ROCKY 9 TEMPLATE BUILDER"
echo "=================================================="

if [ ! -f "${BASE_IMAGE}" ]; then
    echo
    echo "ERROR: Base image not found"
    echo "${BASE_IMAGE}"
    exit 1
fi

echo
echo "Base Image:"
echo "${BASE_IMAGE}"

echo
echo "SHA256:"
shasum -a 256 "${BASE_IMAGE}"

echo
echo "=================================================="
echo " UTM VM SETTINGS"
echo "=================================================="
echo "Name      : rocky9-template"
echo "CPU       : 2"
echo "Memory    : 4096 MB"
echo "Disk      : ${BASE_IMAGE}"
echo "Network   : Shared (NAT)"
echo

mkdir -p "${ROOT_DIR}/runtime/template"

cat > "${ROOT_DIR}/runtime/template/prepare_template.sh" <<'SCRIPT'
#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "=================================================="
echo " ROCKY TEMPLATE PREPARATION"
echo "=================================================="

sudo dnf -y update

sudo dnf -y install \
git \
vim \
jq \
curl \
wget \
rsync \
python3 \
python3-pip \
sudo

if ! id rockstar >/dev/null 2>&1; then
    sudo useradd -m -s /bin/bash rockstar
fi

sudo mkdir -p /home/rockstar/.ssh

if [ -f "${HOME}/.ssh/authorized_keys" ]; then
    sudo cp "${HOME}/.ssh/authorized_keys" \
    /home/rockstar/.ssh/authorized_keys
fi

sudo chown -R rockstar:rockstar /home/rockstar/.ssh
sudo chmod 700 /home/rockstar/.ssh
sudo chmod 600 /home/rockstar/.ssh/authorized_keys 2>/dev/null || true

cat <<SUDO | sudo tee /etc/sudoers.d/rockstar >/dev/null
rockstar ALL=(ALL) NOPASSWD:ALL
SUDO

sudo chmod 440 /etc/sudoers.d/rockstar

sudo hostnamectl set-hostname rocky9-template

sudo cloud-init clean --logs || true

sudo rm -rf /var/lib/cloud/*

sudo truncate -s 0 /etc/machine-id

sudo rm -f /var/lib/dbus/machine-id

sudo rm -f /etc/ssh/ssh_host_*

sudo dnf clean all

echo
echo "=================================================="
echo " TEMPLATE READY"
echo "=================================================="
echo
echo "Power off the VM:"
echo "sudo poweroff"
echo
SCRIPT

chmod +x "${ROOT_DIR}/runtime/template/prepare_template.sh"

echo
echo "=================================================="
echo " NEXT STEPS"
echo "=================================================="
echo
echo "1. Create UTM VM from:"
echo "   ${BASE_IMAGE}"
echo
echo "2. Boot VM"
echo
echo "3. Copy prepare_template.sh to the VM"
echo
echo "4. Execute:"
echo "   bash prepare_template.sh"
echo
echo "5. Power off VM"
echo
echo "6. Take UTM snapshot"
echo
echo "Template Script:"
echo "${ROOT_DIR}/runtime/template/prepare_template.sh"
echo
