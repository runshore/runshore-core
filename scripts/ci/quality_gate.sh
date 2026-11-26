#!/usr/bin/env bash
###############################################################################
# scripts/ci/quality_gate.sh
#
# One command that decides whether the repository is fit to commit / deploy.
# Used by humans before a commit and, later, by the provider-neutral webhook.
#
# Stages (FAIL blocks, WARN informs):
#   1 secrets   tracked/staged secret files + key patterns (+ gitleaks if present)
#   2 shell     bash -n on every script (+ shellcheck report if present)
#   3 go        gofmt, go vet, go test, go build            (ui/backend)
#   4 frontend  npm run build + ESLint count vs baseline   (ui/frontend)
#   5 tidiness  known junk files (warning only)
#
# Options:
#   --skip-frontend      skip stage 4 (faster)
#   --update-baseline    record the current ESLint count as the new baseline
#
# Exit code: 0 = PASS (warnings allowed), 1 = at least one FAIL.
###############################################################################

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${QG_REPO_ROOT:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"
BASELINE_FILE="${SCRIPT_DIR}/eslint-baseline.txt"

SKIP_FRONTEND=0
UPDATE_BASELINE=0
for arg in "$@"; do
    case "${arg}" in
        --skip-frontend) SKIP_FRONTEND=1 ;;
        --update-baseline) UPDATE_BASELINE=1 ;;
        *) echo "Unknown option: ${arg}" >&2; exit 2 ;;
    esac
done

cd "${REPO_ROOT}" || exit 2

RESULTS=()
FAILED=0
record() {   # record <PASS|FAIL|WARN|SKIP> <stage> <detail>
    RESULTS+=("$(printf '%-5s %-10s %s' "$1" "$2" "$3")")
    [[ "$1" == "FAIL" ]] && FAILED=1
    return 0
}
section() { printf '\n=== %s ===\n' "$1"; }

# Files to scan: everything git tracks or has staged (repo may have no commits).
tracked_files() {
    if git rev-parse --git-dir >/dev/null 2>&1; then
        git ls-files --cached 2>/dev/null
    fi
}

###############################################################################
section "1. SECRETS"
###############################################################################
if ! git rev-parse --git-dir >/dev/null 2>&1; then
    record WARN secrets "not a git repository -- staged-file checks skipped"
else
    TRACKED="$(tracked_files)"

    # Known secret files that must never be tracked.
    SECRET_PATH_REGEX='(^|/)(hec-token|otel-password|anthropic\.env|secrets\.env)$|\.lic$|(^|/)\.env$|\.env\.local$|\.local\.env$|^ui/backend/data/settings\.json$|^shared/secrets/runtime/.*\.(env|json)$'
    BAD_PATHS="$(printf '%s\n' "${TRACKED}" | grep -E "${SECRET_PATH_REGEX}" | grep -vE '\.example$' || true)"
    if [[ -n "${BAD_PATHS}" ]]; then
        echo "[FAIL] Secret files are tracked/staged:"
        printf '       %s\n' ${BAD_PATHS}
        echo "       Fix: git rm --cached <file>  (and keep it in .gitignore)"
        record FAIL secrets "$(printf '%s\n' "${BAD_PATHS}" | wc -l | tr -d ' ') secret file(s) tracked"
    else
        echo "[OK] No known secret files tracked"
    fi

    # Key patterns inside tracked text files.
    KEY_REGEX='sk-ant-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|xox[baprs]-[A-Za-z0-9-]{10,}'
    HITS="$(printf '%s\n' "${TRACKED}" | grep -vE '(^|/)(node_modules|dist|vendor)/|\.(png|jpg|gz|tar|zip|pdf)$' |
        while IFS= read -r f; do
            [[ -f "${f}" ]] || continue
            grep -IlE "${KEY_REGEX}" "${f}" 2>/dev/null || true
        done)"
    if [[ -n "${HITS}" ]]; then
        echo "[FAIL] Key-like secrets found in tracked files:"
        printf '       %s\n' ${HITS}
        record FAIL secrets "key patterns in $(printf '%s\n' "${HITS}" | wc -l | tr -d ' ') file(s)"
    else
        echo "[OK] No key patterns in tracked files"
    fi

    if command -v gitleaks >/dev/null 2>&1; then
        if gitleaks protect --staged --no-banner >/dev/null 2>&1; then
            echo "[OK] gitleaks: no leaks in staged changes"
        else
            echo "[FAIL] gitleaks reported leaks (run: gitleaks protect --staged -v)"
            record FAIL secrets "gitleaks findings"
        fi
    else
        echo "[INFO] gitleaks not installed (optional: brew install gitleaks)"
    fi

    [[ -z "${BAD_PATHS}${HITS}" ]] && record PASS secrets "no tracked secrets found"
fi

###############################################################################
section "2. SHELL"
###############################################################################
SHELL_FILES="$(find . -type f -name '*.sh' \
    -not -path '*/node_modules/*' -not -path './runtime/*' -not -path '*/.git/*' \
    -not -name '*.bak' -not -name '*.orig' -not -name '._*' 2>/dev/null | sort)"
SH_TOTAL=0; SH_BAD=0
while IFS= read -r f; do
    [[ -n "${f}" ]] || continue
    SH_TOTAL=$((SH_TOTAL + 1))
    if ! bash -n "${f}" 2>/tmp/qg_bashn.err; then
        SH_BAD=$((SH_BAD + 1))
        echo "[FAIL] ${f}: $(head -1 /tmp/qg_bashn.err)"
    fi
done <<< "${SHELL_FILES}"
if [[ "${SH_BAD}" -gt 0 ]]; then
    record FAIL shell "${SH_BAD} of ${SH_TOTAL} scripts have syntax errors"
else
    echo "[OK] ${SH_TOTAL} scripts pass bash -n"
    record PASS shell "${SH_TOTAL} scripts pass bash -n"
fi
if command -v shellcheck >/dev/null 2>&1; then
    SC_COUNT="$(printf '%s\n' "${SHELL_FILES}" | grep -v '^$' | xargs shellcheck -S error -f gcc 2>/dev/null | grep -c ': error:' || true)"
    echo "[INFO] shellcheck (errors only, not blocking yet): ${SC_COUNT}"
    [[ "${SC_COUNT}" -gt 0 ]] && record WARN shell "shellcheck: ${SC_COUNT} error-level findings (not blocking yet)"
else
    echo "[INFO] shellcheck not installed (optional: brew install shellcheck)"
fi

###############################################################################
section "3. GO BACKEND"
###############################################################################
if [[ ! -f ui/backend/go.mod ]]; then
    record SKIP go "ui/backend/go.mod not found"
elif ! command -v go >/dev/null 2>&1; then
    record FAIL go "go toolchain not installed"
else
    (
        cd ui/backend || exit 1
        UNFORMATTED="$(gofmt -l . 2>/dev/null | grep -v '/vendor/' || true)"
        if [[ -n "${UNFORMATTED}" ]]; then
            echo "[FAIL] gofmt: files need formatting (run: gofmt -w <file>):"
            printf '       %s\n' ${UNFORMATTED}
            exit 11
        fi
        echo "[OK] gofmt"
        go vet ./... || { echo "[FAIL] go vet"; exit 12; }
        echo "[OK] go vet"
        go test ./... || { echo "[FAIL] go test"; exit 13; }
        echo "[OK] go test"
        go build -o /tmp/qg-backend-build . || { echo "[FAIL] go build"; exit 14; }
        rm -f /tmp/qg-backend-build
        echo "[OK] go build"
    )
    case $? in
        0)  record PASS go "gofmt, vet, test, build" ;;
        11) record FAIL go "gofmt: unformatted files" ;;
        12) record FAIL go "go vet failed" ;;
        13) record FAIL go "go test failed" ;;
        14) record FAIL go "go build failed" ;;
        *)  record FAIL go "backend checks failed" ;;
    esac
fi

###############################################################################
section "4. FRONTEND"
###############################################################################
if [[ "${SKIP_FRONTEND}" == "1" ]]; then
    record SKIP frontend "--skip-frontend"
elif [[ ! -f ui/frontend/package.json ]]; then
    record SKIP frontend "ui/frontend/package.json not found"
else
    (
        cd ui/frontend || exit 1
        if npm run build >/tmp/qg_build.log 2>&1; then
            echo "[OK] npm run build"
        else
            tail -15 /tmp/qg_build.log
            echo "[FAIL] npm run build"
            exit 21
        fi
    )
    if [[ $? -ne 0 ]]; then
        record FAIL frontend "build failed"
    else
        # JSON output works on every ESLint version (v9 dropped the "unix"
        # formatter). If ESLint cannot run at all, that is a FAIL -- never 0.
        LINT_JSON="$(cd ui/frontend && npx --no-install eslint src --format json 2>/dev/null)"
        LINT_NOW="$(printf '%s' "${LINT_JSON}" | node -e '
            let d = ""; process.stdin.on("data", c => d += c).on("end", () => {
              try { const r = JSON.parse(d);
                    console.log(r.reduce((n, f) => n + f.errorCount + f.warningCount, 0)); }
              catch { console.log("ERR"); } });' 2>/dev/null)"
        if [[ ! "${LINT_NOW}" =~ ^[0-9]+$ ]]; then
            echo "[FAIL] ESLint could not be run (check: cd ui/frontend && npx eslint src)"
            record FAIL frontend "ESLint did not run"
        elif [[ "${UPDATE_BASELINE}" == "1" || ! -f "${BASELINE_FILE}" ]]; then
            echo "${LINT_NOW}" > "${BASELINE_FILE}"
            echo "[INFO] ESLint baseline recorded: ${LINT_NOW} (${BASELINE_FILE#${REPO_ROOT}/})"
            record PASS frontend "build OK; ESLint baseline set to ${LINT_NOW}"
        else
            LINT_BASE="$(tr -dc '0-9' < "${BASELINE_FILE}")"
            if [[ "${LINT_NOW}" -gt "${LINT_BASE:-0}" ]]; then
                echo "[FAIL] ESLint problems increased: ${LINT_BASE} -> ${LINT_NOW}"
                record FAIL frontend "ESLint ${LINT_BASE} -> ${LINT_NOW} (new problems)"
            else
                echo "[OK] ESLint: ${LINT_NOW} (baseline ${LINT_BASE})"
                record PASS frontend "build OK; ESLint ${LINT_NOW} <= baseline ${LINT_BASE}"
                if [[ "${LINT_NOW}" -lt "${LINT_BASE:-0}" ]]; then
                    echo "[INFO] Fewer problems than baseline -- run with --update-baseline to lock in the improvement"
                fi
            fi
        fi
    fi
fi

###############################################################################
section "5. TIDINESS"
###############################################################################
JUNK="$(find . -maxdepth 6 \( -name 'python3' -path './ui/backend/*' -o -name '*|*' -o -name '*--project=*' -o -name 'null' -path './platform/*' \) \
    -not -path '*/node_modules/*' -not -path '*/.git/*' 2>/dev/null || true)"
if [[ -n "${JUNK}" ]]; then
    echo "[WARN] Junk files (accidental shell redirects?):"
    printf '%s\n' "${JUNK}" | sed 's/^/       /'
    record WARN tidiness "$(printf '%s\n' "${JUNK}" | wc -l | tr -d ' ') junk file(s)"
else
    echo "[OK] No known junk files"
    record PASS tidiness "no known junk files"
fi

###############################################################################
section "CLOUD PARITY"
###############################################################################
# AWS, Azure and GCP must offer the same lifecycle: orchestrators, a clean-check,
# and a destroy that verifies itself. A change to one cloud must reach all three.
PARITY_BAD=0
for p in aws azure gcp; do
    for f in "platform/cloud/${p}/orchestrator/deploy.sh" "platform/cloud/${p}/orchestrator/destroy.sh" "platform/cloud/${p}/validation/check_clean.sh"; do
        [[ -f "${f}" ]] || { echo "[FAIL] ${p}: missing ${f}"; PARITY_BAD=1; }
    done
    grep -qE "k8s_release_cloud_resources|run_eks_orphan_cleanup" "platform/cloud/${p}/orchestrator/destroy.sh" 2>/dev/null \
        || { echo "[FAIL] ${p}: destroy does not release Kubernetes resources before deleting the cluster"; PARITY_BAD=1; }
    grep -q "_destroy_finalize" "platform/cloud/${p}/orchestrator/destroy.sh" 2>/dev/null \
        || { echo "[FAIL] ${p}: destroy does not verify itself (no *_destroy_finalize hook)"; PARITY_BAD=1; }
done
for path in $(grep -oE '"platform/[^"]+\.sh"' ui/backend/platform/cloud_provider.go 2>/dev/null | tr -d '"'); do
    [[ -f "${path}" ]] || { echo "[FAIL] cloud_provider.go points at missing ${path}"; PARITY_BAD=1; }
done
if [[ "${PARITY_BAD}" == "0" ]]; then
    echo "[OK] aws, azure and gcp: orchestrators, clean-checks and self-verifying destroys present"
    record PASS parity "aws/azure/gcp aligned"
else
    record FAIL parity "cloud providers out of step (see above)"
fi

###############################################################################
section "SUMMARY"
###############################################################################
printf '%s\n' "${RESULTS[@]}"
echo
if [[ "${FAILED}" == "1" ]]; then
    echo "QUALITY GATE: FAIL"
    exit 1
fi
echo "QUALITY GATE: PASS"
exit 0
