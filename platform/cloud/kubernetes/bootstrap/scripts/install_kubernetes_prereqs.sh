#!/usr/bin/env bash

set -euo pipefail

echo "=================================================="
echo " INSTALL KUBERNETES PREREQUISITES"
echo "=================================================="

echo
echo "[INFO] Disable swap"
echo

sudo swapoff -a || true

sudo sed -i '/ swap / s/^/#/' /etc/fstab

echo
echo "[INFO] Load kernel modules"
echo

cat <<MODULES_EOF | sudo tee /etc/modules-load.d/k8s.conf
overlay
br_netfilter
MODULES_EOF

sudo modprobe overlay
sudo modprobe br_netfilter

echo
echo "[INFO] Configure sysctl"
echo

cat <<SYSCTL_EOF | sudo tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
SYSCTL_EOF

sudo sysctl --system

echo
echo "[INFO] Install Kubernetes packages"
echo

sudo apt-get update

sudo apt-get install -y \
ca-certificates \
curl \
gnupg \
apt-transport-https

sudo mkdir -p /etc/apt/keyrings

curl -fsSL \
"https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key" \
| sudo gpg --dearmor --batch --yes \
-o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

echo \
'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /' \
| sudo tee /etc/apt/sources.list.d/kubernetes.list

sudo apt-get update

sudo apt-get install -y \
containerd \
kubelet \
kubeadm \
kubectl

sudo apt-mark hold \
containerd \
kubelet \
kubeadm \
kubectl

echo
echo "[INFO] Configure containerd"
echo

sudo mkdir -p /etc/containerd

containerd config default \
| sudo tee /etc/containerd/config.toml >/dev/null

sudo sed -i \
's/SystemdCgroup = false/SystemdCgroup = true/g' \
/etc/containerd/config.toml

sudo systemctl restart containerd

sudo systemctl enable containerd

echo
echo "=================================================="
echo " KUBERNETES PREREQUISITES INSTALLED"
echo "=================================================="
