#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

mkdir -p "${ROOT_DIR}/runtime/template"

cat > "${ROOT_DIR}/runtime/template/prepare_template.sh" <<'SCRIPT'
#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "=================================================="
echo " ROCKY 9 TEMPLATE PREPARATION"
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

if [ -f /home/rockstar/.ssh/authorized_keys ]; then
    sudo chmod 600 /home/rockstar/.ssh/authorized_keys
fi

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
echo " TEMPLATE VALIDATION"
echo "=================================================="

hostnamectl --static

id rockstar

echo
echo "Machine ID"
echo "----------"
ls -l /etc/machine-id

echo
echo "SSH Host Keys"
echo "-------------"
ls -l /etc/ssh/ssh_host_* 2>/dev/null || true

echo
echo "=================================================="
echo " TEMPLATE READY FOR SNAPSHOT"
echo "=================================================="
echo
echo "Run:"
echo "sudo poweroff"
echo
SCRIPT

chmod +x "${ROOT_DIR}/runtime/template/prepare_template.sh"

echo
echo "=================================================="
echo " ROCKY TEMPLATE BUILD CHECKLIST"
echo "=================================================="

echo
echo "UTM SETTINGS"
echo "------------"
echo "Name      : rocky9-template"
echo "CPU       : 2"
echo "Memory    : 4096 MB"
echo "Disk      : 60 GB"
echo "Network   : Shared (NAT)"
echo

echo "Base Image"
echo "----------"
echo "${HOME}/infrastructure/images/base/Rocky-9-GenericCloud.latest.x86_64.qcow2"
echo

echo "After First Boot"
echo "----------------"
echo "1. Determine IP:"
echo "   ip addr"
echo
echo "2. Copy Script:"
echo "   scp ${ROOT_DIR}/runtime/template/prepare_template.sh rocky@<IP>:/tmp/"
echo
echo "3. Execute:"
echo "   ssh rocky@<IP>"
echo "   bash /tmp/prepare_template.sh"
echo
echo "4. Shutdown:"
echo "   sudo poweroff"
echo
echo "5. Take UTM Snapshot:"
echo "   rocky9-template-clean"
echo

echo "Template Script Created:"
echo "${ROOT_DIR}/runtime/template/prepare_template.sh"
echo
