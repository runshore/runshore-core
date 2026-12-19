#!/usr/bin/env bash
###############################################################################
# observability/pmm/registration/kubernetes/inventory.sh  (dbplat-pmm-inventory)
# PMM registration on Kubernetes, judged the SAME way as the app's Registration
# status (ui/backend/routes/registration_status.go): PMM server's inventory
# (`pmm-admin inventory list services`), service type of the database, name
# containing the cluster name (PostgreSQL: any), PMM's own pmm-server-* ignored.
#   inventory.sh check  <mysql|mongodb|postgres>   0 = registered, 1 = not
#   inventory.sh remove <mysql|mongodb|postgres>   removes every matching service
#                                                  (with its agents); 1 if any is left
# Registration is done through the pmm-client pod, so the PMM server pod's own
# `pmm-admin list` never shows it -- that is why UNREGISTER used to say "already
# absent" and leave Registration TRUE.
###############################################################################
set -Eeuo pipefail
CMD="${1:-}"; DB="${2:-}"; NS="${PMM_NAMESPACE:-pmm}"
case "${DB}" in
    mysql)    TYPE=MySQL;      RES=pxc;   LABEL="MySQL (PXC) cluster" ;;
    mongodb)  TYPE=MongoDB;    RES=psmdb; LABEL="MongoDB (PSMDB) cluster" ;;
    postgres) TYPE=PostgreSQL; RES="";    LABEL="PostgreSQL cluster" ;;
    *) echo "Usage: $0 check|remove mysql|mongodb|postgres"; exit 2 ;;
esac
CLUSTER=""
[[ -n "${RES}" ]] && CLUSTER="$(kubectl get "${RES}" -A -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
POD="$(kubectl get pods -n "${NS}" -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[[ -n "${POD}" ]] || { echo "[ERROR] PMM server is not running in namespace ${NS}"; exit 1; }

matches() {   # "<name> <id>" per matching service
    kubectl exec -n "${NS}" "${POD}" -- pmm-admin inventory list services 2>/dev/null |
        awk -v t="${TYPE}" -v c="${CLUSTER}" '$1 == t && $2 !~ /^pmm-server-/ && (c == "" || index($2, c) > 0) { print $2, $NF }'
}

echo "[INFO] PMM inventory: ${TYPE} services${CLUSTER:+ named *${CLUSTER}*} (what Registration status reads)"
FOUND="$(matches || true)"
case "${CMD}" in
    check)
        if [[ -n "${FOUND}" ]]; then
            printf '%s\n' "${FOUND}" | while read -r n i; do echo "[OK] ${LABEL} registered in PMM: service ${n} (id ${i})"; done
            exit 0
        fi
        echo "[FAIL] ${LABEL} is not registered in PMM (Registration shows FALSE) -- press REGISTER"
        exit 1 ;;
    remove)
        if [[ -z "${FOUND}" ]]; then echo "[OK] nothing left in PMM inventory -- Registration shows FALSE"; exit 0; fi
        printf '%s\n' "${FOUND}" | while read -r n i; do
            echo "  \$ pmm-admin inventory remove service --force ${i}    (${n})"
            kubectl exec -n "${NS}" "${POD}" -- pmm-admin inventory remove service --force "${i}" 2>&1 | sed 's/^/    /' || true
        done
        sleep 2
        LEFT="$(matches || true)"
        if [[ -n "${LEFT}" ]]; then
            echo "[ERROR] still in PMM inventory: $(printf '%s ' ${LEFT})"
            exit 1
        fi
        echo "[OK] removed from PMM inventory -- Registration shows FALSE"
        exit 0 ;;
    *) echo "Usage: $0 check|remove mysql|mongodb|postgres"; exit 2 ;;
esac
