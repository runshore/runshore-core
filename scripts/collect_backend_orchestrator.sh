#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="${1:-$HOME/platform-orchestration-next}"

BACKEND="${ROOT}/ui/backend"

echo
echo "=========================================================="
echo " BACKEND ORCHESTRATOR DISCOVERY"
echo "=========================================================="
echo
echo "Repository : ${ROOT}"
echo "Backend    : ${BACKEND}"
echo

if [[ ! -d "${BACKEND}" ]]; then
    echo "[ERROR] Backend not found:"
    echo "        ${BACKEND}"
    exit 1
fi

OUT="$(mktemp "/tmp/backend_orchestrator_XXXXXX.txt")"

exec > >(tee "${OUT}") 2>&1

section() {
    echo
    echo "=================================================================="
    echo "$1"
    echo "=================================================================="
}

section "GO VERSION"

go version || true

section "BACKEND TREE"

find "${BACKEND}" \
    -maxdepth 3 \
    -type f \
    | sort

section "ORCHESTRATOR FILES"

find "${BACKEND}" \
    \( \
        -name "plan.go" \
        -o -name "orchestrator.go" \
        -o -name "runner.go" \
        -o -name "register.go" \
        -o -name "router.go" \
        -o -name "routes.go" \
    \) \
    | sort

FILES=(
"${BACKEND}/platform/plan.go"
"${BACKEND}/platform/orchestrator.go"
"${BACKEND}/execution/runner.go"
"${BACKEND}/routes/register.go"
"${BACKEND}/routes/router.go"
"${BACKEND}/routes/routes.go"
)

for f in "${FILES[@]}"
do
    if [[ -f "$f" ]]
    then
        section "$f"
        cat "$f"
    else
        section "$f (NOT FOUND)"
    fi
done

section "RunScript REFERENCES"

grep -Rns "RunScript(" "${BACKEND}" || true

section "validDeployActions"

grep -Rns "validDeployActions" "${BACKEND}" || true

section "validDestroyActions"

grep -Rns "validDestroyActions" "${BACKEND}" || true

section "RegisterOrchestrator"

grep -Rns "RegisterOrchestrator" "${BACKEND}" || true

section "/api/v1/orchestrator"

grep -Rns "/api/v1/orchestrator" "${BACKEND}" || true

section "GO BUILD"

(
cd "${BACKEND}"
go build ./...
)

echo
echo "=========================================================="
echo " COMPLETE"
echo "=========================================================="
echo
echo "Output written to:"
echo "  ${OUT}"
echo
