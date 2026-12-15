#!/usr/bin/env bash
# Apply the reviewed New Relic Kubernetes network fix in the Lima guest.
# Removes only the Docker-only network helper source/call and duplicate unquoted
# ENV_FILE source from observability/newrelic/deploy/kubernetes/deploy.sh.
set -Eeuo pipefail

EXPECTED_BRANCH="work/containerd-runtime"
RELATIVE_TARGET="observability/newrelic/deploy/kubernetes/deploy.sh"
SCRIPT_BASENAME="runshore-newrelic-k8s-network-fix-lima-20261210.sh"
BACKUP_ROOT="${HOME}/RunShore-Safe-Backups"

say() { printf '%s\n' "$*"; }
die() { say "[FAIL] $*" >&2; exit 1; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die "Run this from inside the Lima RunShore Git repository."
cd "$ROOT"
BRANCH="$(git branch --show-current)"
[[ "$BRANCH" == "$EXPECTED_BRANCH" ]] || die "Expected branch ${EXPECTED_BRANCH}; found ${BRANCH:-detached HEAD}. No changes made."
TARGET="${ROOT}/${RELATIVE_TARGET}"
[[ -f "$TARGET" ]] || die "Target file not found: ${TARGET}"

# Avoid overwriting any pre-existing edits to the target file.
if ! git diff --quiet -- "$RELATIVE_TARGET" || ! git diff --cached --quiet -- "$RELATIVE_TARGET"; then
  die "Target already has tracked or staged changes. Review those first; no changes made."
fi

# Confirm the exact source lines from the user's Lima output are present once.
count_line() { grep -Fxc -- "$1" "$TARGET" || true; }
DOCKER_SOURCE='source "${ROOT_DIR}/shared/lib/docker_network.sh"'
DUP_ENV_SOURCE='source ${ENV_FILE}'
NETWORK_CALL='ensure_assessment_network'
KEEP_ENV_SOURCE='[ -f "${ENV_FILE}" ] && source "${ENV_FILE}"'
[[ "$(count_line "$DOCKER_SOURCE")" == "1" ]] || die "Expected exactly one Docker network helper source; no changes made."
[[ "$(count_line "$DUP_ENV_SOURCE")" == "1" ]] || die "Expected exactly one duplicate unquoted ENV_FILE source; no changes made."
[[ "$(count_line "$NETWORK_CALL")" == "1" ]] || die "Expected exactly one ensure_assessment_network call; no changes made."
[[ "$(count_line "$KEEP_ENV_SOURCE")" == "1" ]] || die "The guarded ENV_FILE source is missing or changed; no changes made."

DEST_SCRIPT="${ROOT}/tools/${SCRIPT_BASENAME}"
[[ ! -e "$DEST_SCRIPT" ]] || die "Refusing to overwrite ${DEST_SCRIPT}. Rename or inspect that file first."
[[ -d "${ROOT}/tools" ]] || die "Repository tools directory is missing."

TMP="$(mktemp "${TARGET}.tmp.XXXXXX")"
cleanup() { rm -f -- "$TMP"; }
trap cleanup EXIT

awk \
  -v docker_source="$DOCKER_SOURCE" \
  -v duplicate_env="$DUP_ENV_SOURCE" \
  -v network_call="$NETWORK_CALL" \
  '$0 == docker_source || $0 == duplicate_env || $0 == network_call { next } { print }' \
  "$TARGET" > "$TMP"
chmod --reference="$TARGET" "$TMP"

say "============================================================"
say "NEW RELIC KUBERNETES NETWORK FIX — LIMA GUEST"
say "============================================================"
say "Repository: ${ROOT}"
say "Branch:     ${BRANCH}"
say "Target:     ${RELATIVE_TARGET}"
say ""
say "Proposed change (only three Docker-only lines removed):"
if diff -u -- "$TARGET" "$TMP"; then
  die "No difference generated; no changes made."
else
  DIFF_RC=$?
  [[ "$DIFF_RC" -eq 1 ]] || die "diff failed with exit ${DIFF_RC}; no changes made."
fi
say ""
say "This does not deploy New Relic, restart services, stage, commit or push."
say "It preserves shared/lib/docker_network.sh for Docker-edition callers."
say ""
say "(Type y and Enter. Do not paste other commands while this waits.)"
read -r APPROVAL
[[ "$APPROVAL" == "y" ]] || die "Not approved. No application files changed."

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="${BACKUP_ROOT}/newrelic-k8s-network-fix-lima-${STAMP}"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
BACKUP="${BACKUP_DIR}/deploy.sh.before"
cp -p -- "$TARGET" "$BACKUP"

# Preserve this exact script in the repository without replacing another file.
cp -p -- "$0" "$DEST_SCRIPT"

if ! mv -f -- "$TMP" "$TARGET"; then
  cp -p -- "$BACKUP" "$TARGET"
  die "Could not install corrected file; original restored from ${BACKUP}."
fi

VALID=1
if ! bash -n "$TARGET"; then
  say "[FAIL] bash -n failed; restoring backup."
  VALID=0
fi
if [[ "$VALID" -eq 1 ]] && ! git diff --check -- "$RELATIVE_TARGET"; then
  say "[FAIL] git diff --check failed; restoring backup."
  VALID=0
fi
if [[ "$VALID" -eq 1 ]] && grep -nE 'docker_network\.sh|ensure_assessment_network|source \$\{ENV_FILE\}' "$TARGET"; then
  say "[FAIL] A Docker-only line remains; restoring backup."
  VALID=0
fi
if [[ "$VALID" -eq 1 ]] && ! grep -Fq -- "$KEEP_ENV_SOURCE" "$TARGET"; then
  say "[FAIL] Guarded ENV_FILE source was not preserved; restoring backup."
  VALID=0
fi

if [[ "$VALID" -ne 1 ]]; then
  cp -p -- "$BACKUP" "$TARGET"
  bash -n "$TARGET" || die "Restore attempted but original file now fails bash -n; inspect ${BACKUP}."
  die "Validation failed; original restored. Backup: ${BACKUP}"
fi

say ""
say "============================================================"
say "CORRECTION RESULT"
say "============================================================"
say "Target: ${RELATIVE_TARGET}"
say "Branch: ${BRANCH}"
say "Backup: ${BACKUP}"
say "Validation: bash -n PASS"
say "Validation: git diff --check PASS"
say "Docker-only network source/call and duplicate unquoted ENV_FILE source removed."
say "Shared Docker helper left unchanged."
say "Script copied to: tools/${SCRIPT_BASENAME}"
say "No New Relic deployment was run. No commit or push was made."
say ""
git diff -- "$RELATIVE_TARGET"
say ""
git status --short --branch -- "$RELATIVE_TARGET" "tools/${SCRIPT_BASENAME}"
