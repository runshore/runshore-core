#!/usr/bin/env bash
###############################################################################
# platform/local/minikube/databases_lifecycle.sh  pause|resume
#
# Gracefully stop (pause) or restart (resume) every operator-managed database
# in the local Kubernetes cluster, KEEPING all data (PVCs are untouched).
#
# Why: stopping minikube / quitting Docker kills every database pod at once.
# For Percona XtraDB Cluster that is a FULL CLUSTER CRASH (needs RECOVER).
# Pausing first lets each operator shut its nodes down in order, so the next
# start needs no recovery.
#
#   PXC   (pxc)                          spec.pause: true|false
#   PSMDB (psmdb)                        spec.pause: true|false
#   CNPG  (clusters.postgresql.cnpg.io)  annotation cnpg.io/hibernation=on|off
#
# pause : exit 1 if any database pods are still running after the timeout
#         (callers must NOT stop the cluster in that case).
# resume: PXC waits for full cluster convergence before reporting success.
#         PSMDB/CNPG retain their existing best-effort resume behaviour.
###############################################################################

set -uo pipefail

ACTION="${1:-}"
CONTEXT="${KUBE_CONTEXT:-${MINIKUBE_PROFILE:-minikube}}"
PAUSE_TIMEOUT="${DB_PAUSE_TIMEOUT:-300}"
RESUME_TIMEOUT="${DB_RESUME_TIMEOUT:-900}"

case "${ACTION}" in
    pause|resume) ;;
    *) echo "Usage: $0 pause|resume" >&2; exit 2 ;;
esac

k() { kubectl --context "${CONTEXT}" --request-timeout=20s "$@"; }

echo "=================================================="
echo " DATABASES: $(echo "${ACTION}" | tr a-z A-Z) (context: ${CONTEXT})"
echo "=================================================="

if ! k get nodes >/dev/null 2>&1; then
    echo "[OK] Kubernetes not reachable -- nothing to ${ACTION}."
    exit 0
fi

# "<namespace> <name>" for every instance of a custom resource type
# (empty when the CRD is not installed).
instances() {
    k get "$1" -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null | sed '/^$/d'
}

# Wait until no pod in <ns> matches the regex; returns 1 on timeout.
wait_pods_gone() {
    local ns="$1" regex="$2" label="$3" elapsed=0 left
    while [[ "${elapsed}" -lt "${PAUSE_TIMEOUT}" ]]; do
        left="$(k get pods -n "${ns}" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | grep -E "${regex}" || true)"
        if [[ -z "${left}" ]]; then
            echo "[OK] ${label}: all database pods stopped"
            return 0
        fi
        sleep 5
        elapsed=$((elapsed + 5))
        echo "       ${label}: waiting (${elapsed}s) -- $(echo "${left}" | wc -l | tr -d ' ') pod(s) still running"
    done
    echo "[ERROR] ${label}: database pods still running after ${PAUSE_TIMEOUT}s:" >&2
    echo "${left}" >&2
    return 1
}

# Run a change; retry when the operator's admission webhook is not ready yet
# (seen live right after a restart: x509 "certificate signed by unknown
# authority" from validationwebhook.pxc.percona.com).
retry_change() {
    local attempt out
    for attempt in 1 2 3 4 5 6; do
        if out="$("$@" 2>&1)"; then
            return 0
        fi
        if echo "${out}" | grep -qiE 'webhook|x509|certificate|connection refused|no endpoints|i/o timeout'; then
            echo "       operator not ready yet (attempt ${attempt}/6) -- retrying in 15s"
            sleep 15
            continue
        fi
        echo "${out}" >&2
        return 1
    done
    echo "${out}" >&2
    return 1
}

# Wait for database operator deployments before changing their resources.
wait_operators() {
    local ns name
    while read -r ns name; do
        [[ -n "${name:-}" ]] || continue
        echo "[WAIT] Operator ${ns}/${name}"
        kubectl --context "${CONTEXT}" rollout status "deploy/${name}" -n "${ns}" --timeout=180s >/dev/null 2>&1 ||
            echo "[WARN] Operator ${ns}/${name} not Available after 180s (continuing; changes are retried)"
    done < <(k get deploy -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null |
        grep -iE 'operator|cloudnative-pg|cnpg' || true)
}

# PXC resume readiness contract.
#
# A resumed PXC is considered ready only when every expected PXC member:
#   - has a Kubernetes Ready=True Pod condition
#   - reports wsrep_local_state_comment=Synced
#   - reports wsrep_cluster_status=Primary
#   - reports wsrep_ready=ON
#   - reports the expected wsrep_cluster_size
#
# This follows the readiness semantics already used by the MySQL deployment,
# assessment, replication and failover paths in this repository.
wait_pxc_resume_ready() {
    local namespace="$1"
    local name="$2"
    local start
    local target
    local healthy
    local ordinal
    local pod
    local pod_ready
    local wsrep_result
    local wsrep_state
    local wsrep_cluster
    local wsrep_ready
    local wsrep_size
    local root_password
    local elapsed

    echo "[WAIT] MySQL PXC ${namespace}/${name}: waiting for full cluster convergence"

    root_password="$(
        k get secret "${name}-secrets" \
            -n "${namespace}" \
            -o jsonpath='{.data.root}' 2>/dev/null |
            base64 -d
    )"

    if [[ -z "${root_password}" ]]; then
        echo "[ERROR] Unable to read PXC root credential from ${name}-secrets" >&2
        return 1
    fi

    start="$(date +%s)"

    while true; do
        target="$(
            k get pxc "${name}" \
                -n "${namespace}" \
                -o jsonpath='{.spec.pxc.size}' 2>/dev/null || true
        )"

        if [[ ! "${target}" =~ ^[0-9]+$ ]] || (( target < 1 )); then
            echo "[ERROR] Invalid PXC target size: ${target:-empty}" >&2
            unset root_password
            return 1
        fi

        healthy=0

        for (( ordinal=0; ordinal<target; ordinal++ )); do
            pod="${name}-pxc-${ordinal}"

            pod_ready="$(
                k get pod "${pod}" \
                    -n "${namespace}" \
                    -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' \
                    2>/dev/null || true
            )"

            if [[ "${pod_ready}" != "True" ]]; then
                echo "[INFO] ${pod}: Pod Ready=${pod_ready:-<empty>}"
                continue
            fi

            # Same query form as the working manual check: no sh -c wrapper, so the
            # single-quoted SQL string values reach MySQL intact.
            wsrep_error=""
            if ! wsrep_result="$(
                k exec \
                    -n "${namespace}" \
                    "${pod}" \
                    -c pxc -- \
                    env MYSQL_PWD="${root_password}" \
                    mysql -h127.0.0.1 -P3306 -uroot -N -B \
                    -e "SHOW STATUS WHERE Variable_name IN ('wsrep_local_state_comment','wsrep_cluster_status','wsrep_ready','wsrep_cluster_size');" \
                    2>&1
            )"; then
                wsrep_error="${wsrep_result}"
                wsrep_result=""
            fi

            wsrep_state="$(awk -F'\t' '$1=="wsrep_local_state_comment"{print $2}' <<< "${wsrep_result}")"
            wsrep_cluster="$(awk -F'\t' '$1=="wsrep_cluster_status"{print $2}' <<< "${wsrep_result}")"
            wsrep_ready="$(awk -F'\t' '$1=="wsrep_ready"{print $2}' <<< "${wsrep_result}")"
            wsrep_size="$(awk -F'\t' '$1=="wsrep_cluster_size"{print $2}' <<< "${wsrep_result}")"

            if [[ -n "${wsrep_error}" ]]; then
                echo "[WARN] ${pod}: status query failed: $(echo "${wsrep_error}" | tail -1)"
            fi

            if [[ "${wsrep_state}" == "Synced" &&
                  "${wsrep_cluster}" == "Primary" &&
                  "${wsrep_ready}" == "ON" &&
                  "${wsrep_size}" == "${target}" ]]
            then
                echo "[OK] ${pod}: Synced / Primary / wsrep_ready=ON / cluster_size=${wsrep_size}"
                healthy=$((healthy + 1))
            else
                echo "[INFO] ${pod}: WSREP not converged"
                echo "       state=${wsrep_state:-<empty>}"
                echo "       cluster=${wsrep_cluster:-<empty>}"
                echo "       wsrep_ready=${wsrep_ready:-<empty>}"
                echo "       cluster_size=${wsrep_size:-<empty>}"
            fi
        done

        elapsed=$(( $(date +%s) - start ))
        echo "[INFO] PXC health: ${healthy}/${target} (${elapsed}s)"

        if (( healthy == target )); then
            unset root_password
            echo "[OK] MySQL PXC ${namespace}/${name}: cluster fully ready"
            return 0
        fi

        if (( elapsed >= RESUME_TIMEOUT )); then
            unset root_password
            echo "[ERROR] MySQL PXC ${namespace}/${name}: cluster did not converge within ${RESUME_TIMEOUT}s" >&2
            return 1
        fi

        sleep 10
    done
}

FOUND=0
FAILED=0

if [[ "${ACTION}" == "resume" ]]; then
    wait_operators
fi

# ---------- Percona XtraDB Cluster (MySQL) ----------
while read -r ns name; do
    [[ -n "${name:-}" ]] || continue
    FOUND=$((FOUND + 1))
    if [[ "${ACTION}" == "pause" ]]; then
        echo "[PAUSE] MySQL PXC ${ns}/${name}"
        k patch pxc "${name}" -n "${ns}" --type=merge -p '{"spec":{"pause":true}}' >/dev/null &&
            wait_pods_gone "${ns}" "^${name}-pxc-[0-9]+$" "MySQL ${ns}/${name}" ||
            FAILED=$((FAILED + 1))
    else
        echo "[RESUME] MySQL PXC ${ns}/${name}"
        if retry_change k patch pxc "${name}" -n "${ns}" --type=merge -p '{"spec":{"pause":false}}'; then
            if ! wait_pxc_resume_ready "${ns}" "${name}"; then
                echo "[ERROR] MySQL ${ns}/${name} did not become ready after resume" >&2
                FAILED=$((FAILED + 1))
            fi
        else
            echo "[ERROR] Could not resume MySQL ${ns}/${name}" >&2
            FAILED=$((FAILED + 1))
        fi
    fi
done < <(instances pxc)

# ---------- Percona Server for MongoDB ----------
while read -r ns name; do
    [[ -n "${name:-}" ]] || continue
    FOUND=$((FOUND + 1))
    if [[ "${ACTION}" == "pause" ]]; then
        echo "[PAUSE] MongoDB PSMDB ${ns}/${name}"
        k patch psmdb "${name}" -n "${ns}" --type=merge -p '{"spec":{"pause":true}}' >/dev/null &&
            wait_pods_gone "${ns}" "^${name}-(rs[0-9]+|cfg|mongos)-[0-9]+$" "MongoDB ${ns}/${name}" ||
            FAILED=$((FAILED + 1))
    else
        echo "[RESUME] MongoDB PSMDB ${ns}/${name}"
        retry_change k patch psmdb "${name}" -n "${ns}" --type=merge -p '{"spec":{"pause":false}}' ||
            { echo "[WARN] Could not resume MongoDB ${ns}/${name}"; FAILED=$((FAILED + 1)); }
    fi
done < <(instances psmdb)

# ---------- CloudNativePG (PostgreSQL) ----------
while read -r ns name; do
    [[ -n "${name:-}" ]] || continue
    FOUND=$((FOUND + 1))
    if [[ "${ACTION}" == "pause" ]]; then
        echo "[PAUSE] PostgreSQL CNPG ${ns}/${name} (hibernation)"
        k annotate clusters.postgresql.cnpg.io "${name}" -n "${ns}" --overwrite cnpg.io/hibernation=on >/dev/null &&
            wait_pods_gone "${ns}" "^${name}-[0-9]+$" "PostgreSQL ${ns}/${name}" ||
            FAILED=$((FAILED + 1))
    else
        echo "[RESUME] PostgreSQL CNPG ${ns}/${name}"
        retry_change k annotate clusters.postgresql.cnpg.io "${name}" -n "${ns}" --overwrite cnpg.io/hibernation=off ||
            { echo "[WARN] Could not resume PostgreSQL ${ns}/${name}"; FAILED=$((FAILED + 1)); }
    fi
done < <(instances clusters.postgresql.cnpg.io)

echo
if [[ "${FOUND}" -eq 0 ]]; then
    echo "[OK] No operator-managed databases found."
    exit 0
fi

if [[ "${FAILED}" -gt 0 ]]; then
    echo "[ERROR] ${FAILED} of ${FOUND} database(s) failed to ${ACTION}."
    exit 1
fi

if [[ "${ACTION}" == "pause" ]]; then
    echo "[OK] ${FOUND} database(s) paused cleanly -- data retained."
else
    echo "[OK] ${FOUND} database(s) resumed and ready."
fi
exit 0
