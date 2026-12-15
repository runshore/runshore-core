cd ~/runshore-v2-containerd

echo "===== REPOSITORY ====="
git status --short
git diff --check

echo "===== OPERATING SYSTEM ====="
cat /etc/os-release

echo "===== SYSTEMD ====="
systemctl is-system-running || true

echo "===== INSTALLED TOOLS ====="
for cmd in go node npm k3s kubectl helm docker minikube; do
    printf "%-12s" "$cmd"
    command -v "$cmd" || echo "NOT INSTALLED"
done

echo "===== K3S SERVICE ====="
systemctl is-active k3s || true

echo "===== KUBERNETES CONTEXT ====="
kubectl config current-context 2>/dev/null || true

echo "===== KUBERNETES NODES ====="
kubectl get nodes -o wide 2>&1 || true

echo "===== RUNNING PODS ====="
kubectl get pods -A 2>&1 || true

echo "===== RUNSHORE PREREQUISITES ====="
bash scripts/install/check_prereqs.sh
echo "Preflight exit code: $?"
