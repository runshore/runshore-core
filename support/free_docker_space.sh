#!/usr/bin/env bash
# free_docker_space.sh -- Docker Desktop's disk is full (minikube: RSRC_DOCKER_STORAGE).
# Frees only what is safe to throw away: build cache and untagged ("dangling") images.
# Never removes containers (the stopped minikube container holds your local cluster),
# volumes, or tagged images.
set -uo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
LOG="$(mktemp "${TMPDIR:-/tmp}/free_docker_space.XXXXXX")"
exec > >(tee "$LOG") 2>&1
finish() { rc=$?; sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"; exit $rc; }
trap finish EXIT

echo "== Free Docker disk space =="
docker info >/dev/null 2>&1 || { echo "[FAIL] Docker is not running -- start Docker Desktop and run this again."; exit 1; }

echo
echo "[BEFORE] Docker disk use:"
docker system df

echo
echo "Will remove: all build cache + untagged images. Keeps: every container (incl. minikube),"
echo "every volume, every tagged image."
printf "Free the space now? [y/N] (Type y and Enter. Do not paste other commands while this waits.) "
read -r ans
[[ "${ans}" == "y" || "${ans}" == "Y" ]] || { echo "Nothing changed."; exit 0; }

echo
echo "[1/3] Build cache"
docker builder prune -af 2>&1 | tail -1
if docker buildx version >/dev/null 2>&1; then
  for b in $(docker buildx ls 2>/dev/null | awk 'NR>1 && $1 !~ /^[ \\_]/ {sub(/\*$/,"",$1); print $1}' | sort -u); do
    docker buildx prune --builder "$b" -af >/dev/null 2>&1 && echo "  cleared cache of builder $b"
  done
fi

echo "[2/3] Untagged images"
docker image prune -f 2>&1 | tail -1

echo "[3/3] After:"
docker system df

echo
echo "Largest images still kept (delete only ones you know you don't need):"
docker images --format '{{.Size}}\t{{.Repository}}:{{.Tag}}' | sort -hr 2>/dev/null | head -8

# troubleshooting entry (docs only)
if [[ -d "$REPO/.git" ]] && ! grep -q "dbplat-docker-disk-full" "$REPO/docs/troubleshooting.md"; then
  cat >> "$REPO/docs/troubleshooting.md" <<'DOC_EOF'

### Local DEPLOY: "RSRC_DOCKER_STORAGE: Docker is out of disk space! (/var is at 99%)"
<!-- dbplat-docker-disk-full -->
Docker Desktop's own disk is full (build cache from image builds grows fast, e.g. publishing the
workload images). Run `free_docker_space.sh`: it removes only build cache and untagged images, never
containers (the stopped minikube container holds the local cluster), volumes or tagged images. If it
is still above ~85%, raise Docker Desktop -> Settings -> Resources -> Disk usage limit, then DEPLOY again.
DOC_EOF
  ( cd "$REPO" && git add docs/troubleshooting.md && git commit -q -m "Troubleshooting: Docker out of disk space on local DEPLOY

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01VcfduKZzp9pkAgs8hjnvbW" && echo && echo "[OK] troubleshooting entry committed" ) || true
fi

echo
echo "Now press DEPLOY on Local again."
