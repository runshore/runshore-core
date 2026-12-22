#!/usr/bin/env bash
# Read-only regression test: the containerd edition must not manage legacy runtimes.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
UNINSTALLER="$ROOT_DIR/scripts/install/uninstall_prereqs_linux.sh"
FAIL=0

if [[ ! -f "$UNINSTALLER" ]]; then
    printf '[FAIL] Linux prerequisite uninstaller is missing\n'
    exit 1
fi

if grep -Eiq 'docker|minikube|containerd\.io|/var/lib/containerd' "$UNINSTALLER"; then
    printf '[FAIL] Uninstaller still contains a legacy runtime-removal path\n'
    FAIL=$((FAIL + 1))
else
    printf '[PASS] Uninstaller leaves legacy runtimes and shared containerd data untouched\n'
fi

if bash -n "$UNINSTALLER"; then
    printf '[PASS] Uninstaller shell syntax\n'
else
    printf '[FAIL] Uninstaller shell syntax\n'
    FAIL=$((FAIL + 1))
fi

if [[ "$FAIL" -eq 0 ]]; then
    printf 'RESULT=PASS\n'
    exit 0
fi
printf 'RESULT=FAIL (%s checks failed)\n' "$FAIL"
exit 1
