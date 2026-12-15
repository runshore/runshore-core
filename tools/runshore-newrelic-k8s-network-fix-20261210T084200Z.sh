#!/usr/bin/env bash
###############################################################################
# RunShore New Relic Kubernetes network dependency correction
# Changes ONE tracked application file in the containerd checkout.
# It removes only the Docker bridge-network bootstrap from the Kubernetes
# New Relic deployment entry point, plus a duplicate unquoted env-file source.
# No deployment, install, stage, commit, push, service restart or Docker action.
###############################################################################
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-}"
if [[ -z "${REPO}" ]]; then
    if git -C "${PWD}" rev-parse --show-toplevel >/dev/null 2>&1; then
        REPO="$(git -C "${PWD}" rev-parse --show-toplevel)"
    elif [[ -d "${HOME}/runshore-v2-containerd/.git" ]]; then
        REPO="${HOME}/runshore-v2-containerd"
    else
        echo "[FAIL] Run from the root of a RunShore containerd checkout, or set RUNSHORE_REPO=/path/to/runshore-v2-containerd." >&2
        exit 1
    fi
fi
REL="observability/newrelic/deploy/kubernetes/deploy.sh"
TARGET="${REPO}/${REL}"
BRANCH_EXPECTED="work/containerd-runtime"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="${HOME}/RunShore-Safe-Backups/newrelic-k8s-network-fix-${STAMP}"
REPORT_DIR="${HOME}/Downloads"
[[ -d "${REPORT_DIR}" ]] || REPORT_DIR="${HOME}"
REPORT="${REPORT_DIR}/runshore-newrelic-k8s-network-fix-${STAMP}.txt"

say() { printf '%s\n' "$*"; }
fail() { say "[FAIL] $*" >&2; exit 1; }

say "============================================================"
say "RunShore New Relic Kubernetes network dependency correction"
say "Repository: ${REPO}"
say "Target:     ${REL}"
say "UTC:        ${STAMP}"
say "============================================================"
say
say "This correction removes these Docker-only operations from the Kubernetes deploy script:"
say '  source "${ROOT_DIR}/shared/lib/docker_network.sh"'
say '  source ${ENV_FILE}   (duplicate; the file was already sourced conditionally)'
say '  ensure_assessment_network'
say
say "It leaves shared/lib/docker_network.sh and all Docker-edition scripts untouched."
say "It does NOT deploy New Relic or change Kubernetes resources."
say "Run it from the checkout you want to correct (Mac or Lima)."
say

[[ -d "${REPO}/.git" ]] || fail "RunShore Git checkout not found at ${REPO}."
[[ -f "${TARGET}" ]] || fail "Target file not found: ${TARGET}"
command -v git >/dev/null 2>&1 || fail "git is required."
command -v python3 >/dev/null 2>&1 || fail "python3 is required."

CURRENT_BRANCH="$(git -C "${REPO}" branch --show-current)"
[[ "${CURRENT_BRANCH}" == "${BRANCH_EXPECTED}" ]] || fail "Expected branch ${BRANCH_EXPECTED}; found ${CURRENT_BRANCH}. No application file changed."

UPSTREAM="$(git -C "${REPO}" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
[[ -n "${UPSTREAM}" ]] || fail "Current branch has no configured upstream."
COUNTS="$(git -C "${REPO}" rev-list --left-right --count HEAD...@{upstream})"
[[ "${COUNTS}" == $'0\t0' ]] || fail "Local branch is not identical to its upstream (${COUNTS}). Reconcile Git state before editing."

TARGET_STATUS="$(git -C "${REPO}" status --porcelain -- "${REL}")"
[[ -z "${TARGET_STATUS}" ]] || fail "Target file already has tracked or untracked changes. Preserve and review them before editing."

python3 - "${TARGET}" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
required = [
    'source "${ROOT_DIR}/shared/lib/docker_network.sh"\n',
    'source ${ENV_FILE}\n',
    'ensure_assessment_network\n',
]
for line in required:
    count = s.count(line)
    if count != 1:
        raise SystemExit(f"[FAIL] Expected exactly one occurrence of {line.rstrip()!r}; found {count}. No application file changed.")
print("[PASS] All three exact correction targets are present once.")
PY

say
say "Git branch: ${CURRENT_BRANCH}"
say "Upstream:   ${UPSTREAM}"
say "Ahead/behind: ${COUNTS//$'\t'/ /}"
say "Target file has no existing local changes."

# Preserve the correction script in tools/ without replacing an existing file.
SCRIPT_COPY="${REPO}/tools/runshore-newrelic-k8s-network-fix-${STAMP}.sh"
mkdir -p "${REPO}/tools"
if [[ ! -e "${SCRIPT_COPY}" ]]; then
    cp -p "$0" "${SCRIPT_COPY}"
    say "[OK] Script copied to ${SCRIPT_COPY#"${REPO}/"}"
else
    say "[INFO] Script copy already exists; it was not overwritten."
fi

say
say "Review the proposed three-line removal above."
say "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "${answer}" == "y" ]] || { say "[CANCELLED] No application file changed."; exit 0; }

mkdir -p "${BACKUP_DIR}"
cp -p "${TARGET}" "${BACKUP_DIR}/deploy.sh.before"
if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${BACKUP_DIR}/deploy.sh.before" | tee "${BACKUP_DIR}/SHA256.before"
else
    sha256sum "${BACKUP_DIR}/deploy.sh.before" | tee "${BACKUP_DIR}/SHA256.before"
fi
say "[OK] Original file backed up to ${BACKUP_DIR}"

if ! python3 - "${TARGET}" <<'PY'
import os, pathlib, stat, sys, tempfile
p = pathlib.Path(sys.argv[1])
s = p.read_text()
replacements = [
    ('source "${ROOT_DIR}/shared/lib/docker_network.sh"\n', ''),
    ('source ${ENV_FILE}\n', ''),
    ('ensure_assessment_network\n', ''),
]
for old, new in replacements:
    if s.count(old) != 1:
        raise SystemExit(f"Expected exactly one occurrence of {old.rstrip()!r}; refusing to edit.")
    s = s.replace(old, new, 1)
mode = stat.S_IMODE(p.stat().st_mode)
fd, tmp_name = tempfile.mkstemp(prefix=p.name + '.runshore-', dir=str(p.parent))
try:
    with os.fdopen(fd, 'w') as f:
        f.write(s)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(tmp_name, mode)
    os.replace(tmp_name, p)
except Exception:
    try: os.unlink(tmp_name)
    except FileNotFoundError: pass
    raise
PY
then
    cp -p "${BACKUP_DIR}/deploy.sh.before" "${TARGET}"
    fail "Patch application failed. Original file restored from backup."
fi

if ! bash -n "${TARGET}"; then
    cp -p "${BACKUP_DIR}/deploy.sh.before" "${TARGET}"
    fail "bash -n failed. Original file restored from backup."
fi
if ! git -C "${REPO}" diff --check -- "${REL}"; then
    cp -p "${BACKUP_DIR}/deploy.sh.before" "${TARGET}"
    fail "git diff --check failed. Original file restored from backup."
fi

{
    say "============================================================"
    say "CORRECTION RESULT"
    say "============================================================"
    say "Target: ${REL}"
    say "Branch: ${CURRENT_BRANCH}"
    say "Backup: ${BACKUP_DIR}/deploy.sh.before"
    say "Validation: bash -n PASS"
    say "Validation: git diff --check PASS"
    say
    say "Docker-only network source/call and duplicate unquoted env source removed."
    say "No New Relic deployment was run. No commit or push was made."
    say
    git -C "${REPO}" diff -- "${REL}"
    say
    git -C "${REPO}" status --short --branch -- "${REL}"
} | tee "${REPORT}"

if command -v pbcopy >/dev/null 2>&1; then
    pbcopy < "${REPORT}"
    say "[OK] Report copied to clipboard."
else
    say "[INFO] pbcopy unavailable; report saved to ${REPORT}"
fi
say
say "Correction complete. Review the diff before any sync, deployment, commit or push."
