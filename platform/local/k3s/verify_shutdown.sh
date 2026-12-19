#!/usr/bin/env bash
# platform/local/k3s/verify_shutdown.sh -- confirm k3s and its containers have stopped.
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
banner "VERIFY SHUTDOWN (k3s)"
fail=0
if k3s_active; then echo "[FAIL] k3s service is still active"; fail=1; else echo "[OK] k3s service is stopped"; fi
if pgrep -f containerd-shim >/dev/null 2>&1; then echo "[FAIL] containers are still running ($(pgrep -fc containerd-shim))"; fail=1; else echo "[OK] no containers running"; fi
[[ ${fail} -eq 0 ]] && banner "SHUTDOWN VERIFIED" || { banner "SHUTDOWN NOT COMPLETE"; exit 1; }
