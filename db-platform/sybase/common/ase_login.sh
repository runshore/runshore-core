#!/usr/bin/env bash
###############################################################################
# ase_login.sh  (dbplat-ase-login)
#
# dbplat_ase_login fills SYBASE_PASSWORD for the Kubernetes Sybase scripts:
#   1. from the environment when the caller set it (kept as it is), otherwise
#   2. from Secret ${SYBASE_SECRET:-platform-sybase-credentials} in namespace
#      ${NAMESPACE:-sybase} -- the Secret that
#      db-platform/sybase/deploy/kubernetes/deploy.sh creates.
# SYBASE_USER defaults to sa. Messages go to stderr (callers may parse stdout);
# the value is never printed. Returns 1 when there is no password.
###############################################################################

dbplat_ase_login()
{
    local secret="${SYBASE_SECRET:-platform-sybase-credentials}"
    local namespace="${NAMESPACE:-sybase}"

    SYBASE_USER="${SYBASE_USER:-sa}"

    if [[ -n "${SYBASE_PASSWORD:-}" ]]
    then
        echo "[INFO] ASE login taken from the environment (not shown)." >&2
        return 0
    fi

    SYBASE_PASSWORD="$(
        kubectl get secret "${secret}" -n "${namespace}" -o jsonpath='{.data.password}' 2>/dev/null |
            python3 -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.buffer.read()).decode())' 2>/dev/null ||
            true
    )"

    if [[ -n "${SYBASE_PASSWORD}" ]]
    then
        echo "[INFO] ASE login read from Secret ${secret} (not shown)." >&2
        return 0
    fi

    echo "[FAIL] No ASE password: set SYBASE_PASSWORD, or deploy Sybase so that Secret ${secret}" >&2
    echo "       exists in namespace ${namespace} (db-platform/sybase/deploy/kubernetes/deploy.sh creates it)." >&2
    return 1
}
