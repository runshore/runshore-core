#!/usr/bin/env bash
#
# inventory.sh — snapshot of what's actually installed/running on this Mac.
# Run this on the CURRENT machine (not the fresh one) and paste the output
# back — it lets setup.sh be built from real ground truth instead of
# generic version assumptions.

echo "=================================================="
echo " MAC INVENTORY — $(date)"
echo " macOS $(sw_vers -productVersion 2>/dev/null) — $(uname -m)"
echo "=================================================="

echo
echo "--- Homebrew ---"
if command -v brew >/dev/null 2>&1; then
    brew --version
    echo
    echo "Installed formulae relevant to this platform:"
    brew list --versions 2>/dev/null | grep -iE \
        'kubectl|helm|terraform|lima|colima|docker|go$|node|jq|yq|java|openjdk|python|sysbench|libpq|postgresql|qemu|socket_vmnet|aws-cli|git' \
        || echo "(none of the expected formulae found)"
else
    echo "Homebrew not installed"
fi

echo
echo "--- Tool versions (only if present) ---"
for pair in \
    "git:git --version" \
    "jq:jq --version" \
    "yq:yq --version" \
    "kubectl:kubectl version --client --short" \
    "helm:helm version --short" \
    "terraform:terraform version" \
    "limactl:limactl --version" \
    "colima:colima version" \
    "docker:docker --version" \
    "go:go version" \
    "node:node --version" \
    "npm:npm --version" \
    "java:java -version" \
    "python3:python3 --version" \
    "pgbench:pgbench --version" \
    "sysbench:sysbench --version" \
    "aws:aws --version" \
    "qemu-system-aarch64:qemu-system-aarch64 --version"
do
    cmd="${pair%%:*}"
    full="${pair#*:}"
    if command -v "${cmd}" >/dev/null 2>&1; then
        printf '%-25s ' "${cmd}:"
        eval "${full}" 2>&1 | head -1
    else
        printf '%-25s NOT FOUND\n' "${cmd}:"
    fi
done

echo
echo "--- Lima VMs ---"
if command -v limactl >/dev/null 2>&1; then
    limactl list 2>&1
else
    echo "limactl not installed"
fi

echo
echo "--- kubectl contexts ---"
if command -v kubectl >/dev/null 2>&1; then
    kubectl config get-contexts 2>&1
else
    echo "kubectl not installed"
fi

echo
echo "--- Running processes: docker/lima/kubectl/qemu ---"
ps aux | grep -iE 'docker|lima|qemu|kubectl|colima' | grep -v grep

echo
echo "--- Ports currently listening (dev-relevant range) ---"
lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR==1 || $9 ~ /:(3000|5173|8000|8080|8088|8089|8090|9999|27017|3306|5432)$/'

echo
echo "--- PATH ---"
echo "${PATH}" | tr ':' '\n'

echo
echo "--- Disk space (relevant for Docker/Lima images) ---"
df -h / 2>/dev/null | head -2

echo
echo "=================================================="
echo " END INVENTORY"
echo "=================================================="
