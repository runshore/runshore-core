#!/usr/bin/env bash
# RunShore containerd: read-only investigation of New Relic's Docker dependency.
# Does not edit application files, run deployments, invoke Docker/Podman, or change Git state.
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REPORT="${TMPDIR:-/tmp}/runshore-newrelic-docker-audit-${STAMP}.txt"

if [[ ! -d "$REPO/.git" ]]; then
  printf '[FAIL] Repository not found at: %s\n' "$REPO" >&2
  printf 'Set RUNSHORE_REPO to the containerd repository path and run this script again.\n' >&2
  exit 2
fi

cd "$REPO"

printf '%s\n' '============================================================' | tee "$REPORT"
printf '%s\n' 'RunShore New Relic Docker-dependency audit (READ ONLY)' | tee -a "$REPORT"
printf 'Repository: %s\n' "$REPO" | tee -a "$REPORT"
printf 'UTC: %s\n' "$STAMP" | tee -a "$REPORT"
printf '%s\n' '============================================================' | tee -a "$REPORT"
printf '\nThis audit only reads repository files and local command availability.\n'
printf 'It will NOT deploy, install, edit, stage, commit, push, or stop services.\n'
printf '\n(Type y and Enter. Do not paste other commands while this waits.) '
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo 'Cancelled.'; exit 0; }

run() {
  local label="$1"; shift
  {
    printf '\n--- %s ---\n' "$label"
    printf '$'; printf ' %q' "$@"; printf '\n'
    "$@" 2>&1 || printf '[command exit: %s]\n' "$?"
  } | tee -a "$REPORT"
}

run 'Git branch and current commit' git branch --show-current
run 'Git HEAD' git rev-parse HEAD
run 'Git status (paths only)' git status --short --branch --untracked-files=all

{
  printf '\n--- Local runtime command availability ---\n'
  for cmd in docker podman kubectl nerdctl ctr; do
    if command -v "$cmd" >/dev/null 2>&1; then
      printf '%-10s available at %s\n' "$cmd" "$(command -v "$cmd")"
    else
      printf '%-10s not found\n' "$cmd"
    fi
  done
} | tee -a "$REPORT"

show_file() {
  local path="$1"
  {
    printf '\n--- File: %s ---\n' "$path"
    if [[ -f "$path" ]]; then
      nl -ba "$path" | sed -n '1,260p'
    else
      printf '[not present]\n'
    fi
  } | tee -a "$REPORT"
}

show_file 'shared/lib/docker_network.sh'
show_file 'observability/newrelic/deploy/kubernetes/deploy.sh'

{
  printf '\n--- All references to docker_network.sh and likely helper functions ---\n'
  if command -v rg >/dev/null 2>&1; then
    rg -n --hidden -g '!.git/**' -g '!**/node_modules/**' -g '!**/vendor/**' \
      'docker_network\.sh|docker_network|docker network|docker inspect|docker info|DOCKER_HOST' . || true
  else
    grep -RInE --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=vendor \
      'docker_network\.sh|docker_network|docker network|docker inspect|docker info|DOCKER_HOST' . || true
  fi
} | tee -a "$REPORT"

{
  printf '\n--- New Relic deployment files (paths only) ---\n'
  if [[ -d observability/newrelic ]]; then
    find observability/newrelic -type f -print | sort
  else
    printf '[observability/newrelic directory not found]\n'
  fi
} | tee -a "$REPORT"

{
  printf '\n--- Docker references inside New Relic and shared networking code ---\n'
  for dir in observability/newrelic shared/lib; do
    [[ -d "$dir" ]] || continue
    if command -v rg >/dev/null 2>&1; then
      rg -n --hidden -g '!.git/**' -g '!**/node_modules/**' \
        '\bdocker\b|docker_|DOCKER_' "$dir" || true
    else
      grep -RInE --exclude-dir=.git --exclude-dir=node_modules \
        '\bdocker\b|docker_|DOCKER_' "$dir" || true
    fi
  done
} | tee -a "$REPORT"

{
  printf '\n--- End of audit ---\n'
  printf 'No application files were modified. Report: %s\n' "$REPORT"
} | tee -a "$REPORT"

# Copy this audit script into tools/ without overwriting anything.
SCRIPT_SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
DEST="tools/$(basename "$SCRIPT_SOURCE")"
if [[ -e "$DEST" ]]; then
  DEST="tools/runshore-newrelic-docker-dependency-audit-${STAMP}.sh"
fi
if [[ -f "$SCRIPT_SOURCE" && "$SCRIPT_SOURCE" != "$DEST" ]]; then
  cp -n "$SCRIPT_SOURCE" "$DEST"
  printf '\nCopied audit script to: %s\n' "$DEST" | tee -a "$REPORT"
fi

if command -v pbcopy >/dev/null 2>&1; then
  pbcopy < "$REPORT"
  printf '\n[OK] Report copied to clipboard with pbcopy.\n'
else
  printf '\n[INFO] pbcopy is unavailable. Report saved at: %s\n' "$REPORT"
fi
printf '\nAudit complete. No deployment was run.\n'
