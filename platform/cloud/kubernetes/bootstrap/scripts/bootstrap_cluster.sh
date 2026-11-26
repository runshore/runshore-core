#!/usr/bin/env bash

set -euo pipefail

LOG_FILE="/var/log/bootstrap_cluster.log"

exec > >(tee -a "$LOG_FILE") 2>&1

echo "=================================================="
echo " KUBERNETES CONTROL PLANE BOOTSTRAP"
echo "=================================================="

echo
echo "[INFO] Enable IPv4 forwarding"
echo

cat <<SYSCTL_EOF | sudo tee /etc/sysctl.d/k8s.conf
net.ipv4.ip_forward = 1
SYSCTL_EOF

sudo sysctl --system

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

if [ -f /etc/kubernetes/admin.conf ]
then

    echo
    echo "[INFO] Kubernetes control plane already initialized"
    echo "[INFO] Skipping kubeadm init"
    echo

else

    echo
    echo "[INFO] Initialize Kubernetes control plane"
    echo

    sudo kubeadm init \
    --pod-network-cidr=192.168.0.0/16 \
    --apiserver-advertise-address="$(hostname -I | awk '{print $1}')" \
    --apiserver-cert-extra-sans="$APISERVER_ENDPOINT"

fi

echo
echo "[INFO] Configure kubeconfig"
echo

sudo mkdir -p /home/ubuntu/.kube

sudo cp /etc/kubernetes/admin.conf /home/ubuntu/.kube/config

sudo chown ubuntu:ubuntu /home/ubuntu/.kube/config

export KUBECONFIG=/etc/kubernetes/admin.conf

echo
echo "[INFO] Install Calico"
echo

kubectl apply -f \
https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/calico.yaml

echo
echo "[INFO] Generate join command"
echo

sudo kubeadm token create --print-join-command \
| tee /tmp/kubeadm_join_cmd.sh

chmod +x /tmp/kubeadm_join_cmd.sh

echo
echo "=================================================="
echo " CONTROL PLANE READY"
echo "=================================================="
