#!/usr/bin/env bash

set -Eeuo pipefail

echo "=================================================="
echo " INSTALL KUBERNETES PREREQUISITES"
echo "=================================================="

############################################
# STEP 1 — Disable unattended upgrades
############################################

echo
echo "[STEP 1] Disable unattended upgrades"
echo

sudo systemctl disable --now unattended-upgrades.service || true

sudo systemctl disable --now apt-daily.service || true
sudo systemctl disable --now apt-daily.timer || true

sudo systemctl disable --now apt-daily-upgrade.service || true
sudo systemctl disable --now apt-daily-upgrade.timer || true

sudo systemctl mask apt-daily.service || true
sudo systemctl mask apt-daily-upgrade.service || true

sudo bash -c 'cat > /etc/apt/apt.conf.d/20auto-upgrades <<APTCONF
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
APTCONF'

echo "[OK] Unattended upgrades disabled"

############################################
# STEP 2 — Wait for apt locks
############################################

echo
echo "[STEP 2] Wait for apt locks"
echo

while sudo fuser /var/lib/dpkg/lock >/dev/null 2>&1 \
   || sudo fuser /var/lib/apt/lists/lock >/dev/null 2>&1 \
   || sudo fuser /var/cache/apt/archives/lock >/dev/null 2>&1
do
    echo "[INFO] Waiting for apt locks..."
    sleep 5
done

echo "[OK] apt locks released"

############################################
# STEP 3 — Fully repair apt metadata
############################################

echo
echo "[STEP 3] Repair apt metadata"
echo

sudo rm -rf /var/lib/apt/lists/*

sudo mkdir -p /var/lib/apt/lists/partial

sudo apt-get clean

sudo rm -rf /var/cache/apt/*

sudo dpkg --configure -a || true

echo "[OK] apt metadata repaired"

############################################
# STEP 4 — Disable swap
############################################

echo
echo "[STEP 4] Disable swap"
echo

sudo swapoff -a || true

sudo sed -i.bak '/ swap / s/^/#/' /etc/fstab || true

echo "[OK] Swap disabled"

############################################
# STEP 5 — Configure kernel modules
############################################

echo
echo "[STEP 5] Configure kernel modules"
echo

cat <<K8S_MODULES | sudo tee /etc/modules-load.d/k8s.conf
overlay
br_netfilter
K8S_MODULES

sudo modprobe overlay
sudo modprobe br_netfilter

echo "[OK] Kernel modules configured"

############################################
# STEP 6 — Configure sysctl
############################################

echo
echo "[STEP 6] Configure sysctl"
echo

cat <<K8S_SYSCTL | sudo tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
K8S_SYSCTL

sudo sysctl --system || true

echo "[OK] Sysctl configured"

############################################
# STEP 7 — Install prerequisite packages
############################################

echo
echo "[STEP 7] Install prerequisite packages"
echo

sudo apt-get update

sudo apt-get install -y \
    apt-transport-https \
    ca-certificates \
    curl \
    gnupg

echo "[OK] Prerequisite packages installed"

############################################
# STEP 8 — Configure Kubernetes repository
############################################

echo
echo "[STEP 8] Configure Kubernetes repository"
echo

sudo mkdir -p /etc/apt/keyrings

curl -fsSL \
https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key \
| sudo gpg --dearmor \
-o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

echo \
'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /' \
| sudo tee /etc/apt/sources.list.d/kubernetes.list

echo "[OK] Kubernetes repository configured"

############################################
# STEP 9 — Refresh package cache
############################################

echo
echo "[STEP 9] Refresh package cache"
echo

sudo rm -rf /var/lib/apt/lists/*

sudo mkdir -p /var/lib/apt/lists/partial

sudo apt-get clean

sudo apt-get update

echo "[OK] Package cache refreshed"

############################################
# STEP 10 — Install Kubernetes packages
############################################

echo
echo "[STEP 10] Install Kubernetes packages"
echo

sudo apt-get install -y \
    kubelet \
    kubeadm \
    kubectl \
    containerd

sudo apt-mark hold \
    kubelet \
    kubeadm \
    kubectl

echo "[OK] Kubernetes packages installed"

############################################
# STEP 11 — Configure containerd
############################################

echo
echo "[STEP 11] Configure containerd"
echo

sudo mkdir -p /etc/containerd

containerd config default \
| sudo tee /etc/containerd/config.toml >/dev/null

sudo sed -i \
's/SystemdCgroup = false/SystemdCgroup = true/' \
/etc/containerd/config.toml

sudo systemctl restart containerd

sudo systemctl enable containerd

echo "[OK] containerd configured"

############################################
# STEP 12 — Enable kubelet
############################################

echo
echo "[STEP 12] Enable kubelet"
echo

sudo systemctl enable kubelet

echo "[OK] kubelet enabled"

echo
echo "=================================================="
echo " KUBERNETES PREREQUISITES READY"
echo "=================================================="

