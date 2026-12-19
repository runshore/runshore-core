#!/usr/bin/env bash
# free_docker_space.sh -- frees Podman image-store space on the Linux host (the name is kept; docs and the knowledge index refer to it).
# Removes only untagged ("dangling") Podman images. Never removes containers, volumes, tagged images,
# or anything in K3s containerd (the workload images built for K3s live there and are only rebuilt by a workload start).
# Run it on the Linux host (Lima VM session, or the laptop WSL session).
set -uo pipefail

LOG="$(mktemp "${TMPDIR:-/tmp}/free_podman_space.XXXXXX")"
exec > >(tee "$LOG") 2>&1
finish() { rc=$?; sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"; exit $rc; }
trap finish EXIT

echo "== Free Podman image space =="
command -v podman >/dev/null 2>&1 || { echo "[FAIL] podman is not installed."; exit 1; }
sudo -n true >/dev/null 2>&1 || { echo "[FAIL] passwordless sudo is required for the rootful Podman store."; exit 1; }

echo
echo "[BEFORE] Podman disk use:"
sudo -n podman system df
echo "[BEFORE] Root disk:"; df -h / | tail -1

echo
echo "Will remove: untagged (dangling) Podman images only. Keeps: every container, every volume,"
echo "every tagged image, and everything in K3s containerd."
printf "Free the space now? [y/N] (Type y and Enter. Do not paste other commands while this waits.) "
read -r ans
[[ "${ans}" == "y" || "${ans}" == "Y" ]] || { echo "Nothing changed."; exit 0; }

echo
echo "[1/2] Untagged Podman images"
sudo -n podman image prune -f 2>&1 | tail -1

echo "[2/2] After:"
sudo -n podman system df
df -h / | tail -1

echo
echo "Largest Podman images still kept (delete only ones you know you don't need):"
sudo -n podman images --format '{{.Size}}\t{{.Repository}}:{{.Tag}}' | sort -hr 2>/dev/null | head -8
