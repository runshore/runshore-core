#!/usr/bin/env bash
set -Eeuo pipefail

INSTANCE="runshore-linux"
REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

printf '%s\n' 'RunShore — MySQL Sysbench image-reference inspection'
printf 'WHERE TO RUN: Mac; reads %s inside Lima %s\n' "$REPO" "$INSTANCE"
printf '%s\n' 'Read-only. Does not build/pull/import images, change registry configuration, or modify source files.'
printf '%s\n' '(Type y and Enter. Do not paste other commands while this waits.)'
read -r answer
[[ "$answer" == "y" ]] || { echo 'Cancelled.'; exit 0; }

command -v limactl >/dev/null 2>&1 || { echo '[ERROR] limactl not found on Mac.'; exit 1; }

REMOTE=$(cat <<'REMOTE_EOF'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd

printf '\n===== REPOSITORY AND TARGET FILE STATUS =====\n'
printf 'HEAD: '; git rev-parse --short HEAD
printf 'Branch: '; git branch --show-current
git status --short -- db-platform/mysql/workload/kubernetes/Dockerfile db-platform/mysql/workload/kubernetes/build.sh db-platform/mysql/workload/start.sh

printf '\n===== MYSQL KUBERNETES DOCKERFILE (NUMBERED) =====\n'
if [[ -f db-platform/mysql/workload/kubernetes/Dockerfile ]]; then
  nl -ba db-platform/mysql/workload/kubernetes/Dockerfile
else
  echo '[MISSING] db-platform/mysql/workload/kubernetes/Dockerfile'
fi

printf '\n===== ALL BASE IMAGE DECLARATIONS IN MYSQL WORKLOAD DOCKERFILES =====\n'
find db-platform/mysql/workload -type f \( -name Dockerfile -o -name '*.Dockerfile' \) -print0 |
while IFS= read -r -d '' file; do
  echo "--- $file"
  grep -nE '^[[:space:]]*FROM[[:space:]]+' "$file" || true
done

printf '\n===== BUILD SCRIPT IMAGE REFERENCES =====\n'
grep -nE 'IMAGE|image|podman build|--file|Dockerfile|registr' db-platform/mysql/workload/kubernetes/build.sh || true

printf '\n===== PODMAN AND REGISTRY RESOLUTION CONFIGURATION =====\n'
if command -v podman >/dev/null 2>&1; then podman --version; else echo '[MISSING] podman'; fi
for file in /etc/containers/registries.conf /etc/containers/registries.conf.d/*.conf; do
  [[ -f "$file" ]] || continue
  echo "--- $file"
  sed -n '1,220p' "$file"
done

printf '\n===== SOURCE FILE SHA256 =====\n'
sha256sum db-platform/mysql/workload/kubernetes/Dockerfile db-platform/mysql/workload/kubernetes/build.sh db-platform/mysql/workload/start.sh 2>/dev/null || true
REMOTE_EOF
)

TMP_BASE="${TMPDIR:-/tmp}"
TMP_LOG="$(mktemp "${TMP_BASE%/}/runshore-mysql-image-refs.XXXXXX")"
cleanup() { rm -f "$TMP_LOG"; }
trap cleanup EXIT

set +e
limactl shell "$INSTANCE" -- bash -lc "$REMOTE" 2>&1 | tee "$TMP_LOG"
status=${PIPESTATUS[0]}
set -e

# Keep the inspection script and its output in the repository's ignored tooling/log areas.
limactl shell "$INSTANCE" -- bash -lc 'cd /home/linusbaptiste.guest/runshore-v2-containerd && mkdir -p tools logs/rag'
limactl copy "$SCRIPT_PATH" "$INSTANCE:/home/linusbaptiste.guest/runshore-v2-containerd/tools/$(basename "$SCRIPT_PATH")"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
limactl copy "$TMP_LOG" "$INSTANCE:/home/linusbaptiste.guest/runshore-v2-containerd/logs/rag/mysql-sysbench-image-refs-${STAMP}.log"

if [[ $status -eq 0 ]]; then
  echo
  echo 'Inspection completed. No source/config files changed.'
else
  echo
  echo "[ERROR] Lima inspection exited with status $status."
fi

if command -v pbcopy >/dev/null 2>&1; then
  pbcopy < "$TMP_LOG"
  echo 'Inspection output copied to clipboard.'
fi
exit "$status"
