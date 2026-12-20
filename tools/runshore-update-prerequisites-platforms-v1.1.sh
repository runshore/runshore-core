#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="${HOME}/runshore-v2-containerd"
SOURCE="${HOME}/Downloads/PRE_REQUISITES-v1.1.md"
TARGET="${ROOT}/PRE_REQUISITES.md"
BRANCH_EXPECTED="work/containerd-runtime"

fail() { printf '[STOP] %s\n' "$*" >&2; exit 1; }

[[ -d "${ROOT}/.git" ]] || fail "Repository not found: ${ROOT}"
[[ -f "${SOURCE}" ]] || fail "Updated document not found: ${SOURCE}. Save PRE_REQUISITES-v1.1.md in ~/Downloads first."
[[ -f "${TARGET}" ]] || fail "Existing target document not found: ${TARGET}"

BRANCH="$(git -C "${ROOT}" branch --show-current)"
[[ "${BRANCH}" == "${BRANCH_EXPECTED}" ]] || fail "Expected branch ${BRANCH_EXPECTED}; found ${BRANCH}"
git -C "${ROOT}" ls-files --error-unmatch PRE_REQUISITES.md >/dev/null 2>&1 || fail "PRE_REQUISITES.md is not tracked by Git"

# Do not overwrite an edit to this file or interfere with another staged change.
[[ -z "$(git -C "${ROOT}" status --porcelain -- PRE_REQUISITES.md)" ]] || fail "PRE_REQUISITES.md has existing working-tree or staged changes; inspect them first"
git -C "${ROOT}" diff --cached --quiet || fail "Other changes are already staged; commit or unstage them before this documentation update"

TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT
cp "${SOURCE}" "${TMP}"

# Reject malformed output before proposing it.
if grep -n '[[:blank:]]$' "${TMP}"; then
    fail "Updated document contains trailing whitespace"
fi

printf 'Repository: %s\n' "${ROOT}"
printf 'Branch:     %s\n' "${BRANCH}"
printf '\n===== PROPOSED PRE_REQUISITES.md UPDATE =====\n'
diff -u "${TARGET}" "${TMP}" || [[ "$?" -eq 1 ]]

BACKUP_ROOT="${HOME}/RunShore-Safe-Backups"
STAMP="$(date +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="${BACKUP_ROOT}/prerequisites-platforms-v1.1-${STAMP}"
mkdir -p "${BACKUP_DIR}"
cp -p "${TARGET}" "${BACKUP_DIR}/PRE_REQUISITES.md.before"
printf '\nBackup: %s/PRE_REQUISITES.md.before\n' "${BACKUP_DIR}"

printf '\nApply and stage this PRE_REQUISITES.md-only update? Type y to approve: '
IFS= read -r ANSWER
[[ "${ANSWER}" == "y" ]] || { echo 'Not applied. Existing file unchanged.'; exit 0; }

cp "${TMP}" "${TARGET}"
if ! git -C "${ROOT}" add -- PRE_REQUISITES.md; then
    cp -p "${BACKUP_DIR}/PRE_REQUISITES.md.before" "${TARGET}"
    fail "git add failed; original document restored from backup"
fi

if ! git -C "${ROOT}" diff --cached --check; then
    cp -p "${BACKUP_DIR}/PRE_REQUISITES.md.before" "${TARGET}"
    git -C "${ROOT}" reset -q -- PRE_REQUISITES.md || true
    fail "staged whitespace validation failed; original document restored"
fi

printf '\n===== STAGED RESULT =====\n'
git -C "${ROOT}" diff --cached --stat -- PRE_REQUISITES.md
git -C "${ROOT}" diff --cached -- PRE_REQUISITES.md | sed -n '1,260p'
printf '\n===== STATUS =====\n'
git -C "${ROOT}" status --short
printf '\n[OK] PRE_REQUISITES.md updated and staged. No commit or push performed.\n'
