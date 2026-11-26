#!/usr/bin/env bash
###############################################################################
# k8s_release_cloud_resources.sh -- run BEFORE destroying a cloud cluster.
# Kubernetes created load balancers and volume disks outside Terraform; if the
# cluster is deleted first they are orphaned and keep billing. Releasing them
# while the cluster still runs lets the controllers delete them properly.
#   1. delete LoadBalancer Services (cloud load balancers / IPs)
#   2. delete the database objects first, while their operators still run
#      (an operator lives in the namespace it serves; deleting the namespace
#      first kills it and leaves its object locked by a finalizer forever)
#   3. delete platform namespaces (pods, then PVCs -> PVs -> disks); if one is
#      still terminating after a while, remove leftover locks (finalizers)
#   4. wait until no PersistentVolumes remain (the disks are gone)
# Best effort: always exits 0; the destroy's verify step reports leftovers.
###############################################################################
set -uo pipefail
NS_WAIT="${RELEASE_NS_WAIT_SECONDS:-600}"
PV_WAIT="${RELEASE_PV_WAIT_SECONDS:-300}"
CR_WAIT="${RELEASE_CR_WAIT_SECONDS:-180}"      # dbplat-release-db-objects
STUCK_AFTER="${RELEASE_NS_STUCK_SECONDS:-120}"
k() { kubectl --request-timeout=30s "$@"; }

echo
echo "=================================================="
echo " RELEASE KUBERNETES CLOUD RESOURCES (pre-destroy)"
echo "=================================================="
# SAFETY (2026-10-08): this step deletes every non-system namespace on the
# cluster it is connected to. A cloud destroy once ran it while kubectl
# pointed at local minikube and wiped the local MySQL and PMM. Never touch
# a local cluster here: only a cloud (EKS/AKS/GKE) cluster is released.
_ctx="$(k config view --minify -o jsonpath='{.current-context}' 2>/dev/null || true)"
[[ -n "${_ctx}" ]] || _ctx="$(kubectl config current-context 2>/dev/null || true)"
_srv="$(k config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || true)"
if [[ "${_ctx}" =~ ^(minikube|docker-desktop|docker-for-desktop|rancher-desktop|orbstack|colima.*|kind-.*|k3d-.*|microk8s.*)$ ]] \
   || [[ "${_srv}" =~ ^https?://(localhost|127\.|\[?::1\]?|host\.docker\.internal|192\.168\.(49|58|59|64|67|99|105)\.)  ]]; then
    echo "[SKIP] kubectl is connected to a LOCAL cluster (${_ctx:-unknown}, ${_srv:-no server}) --"
    echo "       not the cloud cluster being destroyed. Nothing released; local namespaces untouched."
    exit 0
fi
# CLOUD MATCH (2026-10-08): release only the cluster of the cloud being
# destroyed -- being connected to GKE while destroying Azure must not wipe GKE.
_want=""
case "${CLOUD_PROVIDER:-}" in
    gcp)   [[ "${_ctx}" == gke_* && ( -z "${GCP_EXPECTED_CLUSTER:-}" || "${_ctx}" == *"_${GCP_EXPECTED_CLUSTER}" ) ]] || _want="GKE cluster ${GCP_EXPECTED_CLUSTER:-}" ;;
    azure) [[ "${_ctx}" == "${AZURE_EXPECTED_CONTEXT:-database-assessment-platform-aks}" ]] || _want="AKS cluster ${AZURE_EXPECTED_CONTEXT:-database-assessment-platform-aks}" ;;
    aws)   [[ "${_ctx}" == arn:aws:eks:* && ( -z "${AWS_EXPECTED_CLUSTER:-}" || "${_ctx}" == *":cluster/${AWS_EXPECTED_CLUSTER}" ) ]] || _want="EKS cluster ${AWS_EXPECTED_CLUSTER:-}" ;;
esac
if [[ -n "${_want}" ]]; then
    echo "[SKIP] kubectl points at ${_ctx:-nothing}, not the ${_want} being destroyed --"
    echo "       nothing released on it (the cloud's own clean-up still removes leftovers)."
    exit 0
fi
if ! k get nodes >/dev/null 2>&1; then
    echo "[OK] cluster not reachable -- nothing to release"
    exit 0
fi
echo "[INFO] context: $(kubectl config current-context 2>/dev/null)"

lbs="$(k get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null)"
if [[ -n "${lbs}" ]]; then
    while read -r ns name; do
        [[ -n "${name}" ]] || continue
        echo "  delete LoadBalancer service ${ns}/${name}"
        k delete svc "${name}" -n "${ns}" --wait=false >/dev/null 2>&1 || true
    done <<< "${lbs}"
else
    echo "[OK] no LoadBalancer services"
fi

SYSTEM='^(default|kube-.*|gke-.*|gmp-.*|azure-.*|calico-.*|tigera-.*|cert-manager)$'
nss="$(k get ns -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | grep -vE "${SYSTEM}" || true)"

# dbplat-release-db-objects (2026-10-21): GCP DESTROY hung 10 minutes on the
# mongodb namespace -- the PerconaServerMongoDB object keeps a finalizer
# (internal.percona.com/release-lock) only its operator removes, and the
# operator runs in that same namespace, so deleting the namespace first
# killed it. Same pattern for every database operator (PXC, CNPG, PSMDB)
# and Splunk, so: delete those objects first, then the namespaces.
DB_KINDS=(
    perconaservermongodbbackups.psmdb.percona.com
    perconaservermongodbrestores.psmdb.percona.com
    perconaservermongodbs.psmdb.percona.com
    perconaxtradbclusterbackups.pxc.percona.com
    perconaxtradbclusterrestores.pxc.percona.com
    perconaxtradbclusters.pxc.percona.com
    scheduledbackups.postgresql.cnpg.io
    backups.postgresql.cnpg.io
    clusters.postgresql.cnpg.io
    standalones.enterprise.splunk.com
)

# "namespace kind/name" for each database object in a platform namespace
db_objects() {
    local kind ns name
    for kind in "${DB_KINDS[@]}"; do
        while read -r ns name; do
            [[ -n "${name}" ]] || continue
            grep -qxF "${ns}" <<< "${nss}" && echo "${ns} ${kind}/${name}"
        done < <(k get "${kind}" -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null)
    done
    return 0
}

remove_locks_on() {   # lines of "namespace kind/name"
    local ns obj
    while read -r ns obj; do
        [[ -n "${obj}" ]] || continue
        echo "  remove lock (finalizers) on ${ns}/${obj}"
        k patch "${obj}" -n "${ns}" --type=merge -p '{"metadata":{"finalizers":[]}}' >/dev/null 2>&1 || true
    done <<< "$1"
}

# Any object still holding a finalizer in a namespace that will not finish
# terminating (pods and PVCs excluded: they release on their own).
stuck_objects_in() {
    local ns="$1" kind name
    while read -r kind; do
        [[ -n "${kind}" ]] || continue
        while read -r name; do
            [[ -n "${name}" ]] && echo "${ns} ${kind}/${name}"
        done < <(k get "${kind}" -n "${ns}" -o jsonpath='{range .items[?(@.metadata.finalizers)]}{.metadata.name}{"\n"}{end}' 2>/dev/null)
    done < <(k api-resources --verbs=list --namespaced -o name 2>/dev/null \
             | grep -vE '^(pods|persistentvolumeclaims|events|events\.events\.k8s\.io|pods\.metrics\.k8s\.io)$')
    return 0
}

if [[ -n "${nss}" ]]; then
    objs="$(db_objects)"
    if [[ -n "${objs}" ]]; then
        echo "[INFO] deleting database objects first, so their operators can clean up: $(awk '{print $2}' <<< "${objs}" | tr '\n' ' ')"
        while read -r ns obj; do
            [[ -n "${obj}" ]] && { k delete "${obj}" -n "${ns}" --wait=false >/dev/null 2>&1 || true; }
        done <<< "${objs}"
        waited=0
        while :; do
            objs="$(db_objects)"
            [[ -z "${objs}" ]] && { echo "[OK] database objects deleted"; break; }
            (( waited >= CR_WAIT )) && {
                echo "[WARN] database objects still deleting after ${CR_WAIT}s -- removing their locks"
                remove_locks_on "${objs}"
                break
            }
            sleep 10; waited=$((waited + 10))
            (( waited % 60 == 0 )) && echo "  ... still deleting database objects ($(wc -l <<< "${objs}" | tr -d ' ') left, ${waited}s)"
        done
    fi
fi

if [[ -n "${nss}" ]]; then
    echo "[INFO] deleting platform namespaces: $(echo "${nss}" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    k delete ns ${nss} --wait=false >/dev/null 2>&1 || true
    waited=0
    while (( waited < NS_WAIT )); do
        left="$(k get ns -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | grep -xF "${nss}" || true)"
        [[ -z "${left}" ]] && { echo "[OK] namespaces deleted"; break; }
        if (( waited >= STUCK_AFTER && (waited - STUCK_AFTER) % 120 == 0 )); then
            echo "[INFO] still terminating after ${waited}s -- removing leftover locks (finalizers)"
            while read -r ns; do
                [[ -n "${ns}" ]] && remove_locks_on "$(stuck_objects_in "${ns}")"
            done <<< "${left}"
        fi
        sleep 10; waited=$((waited + 10))
        (( waited % 60 == 0 )) && echo "  ... still deleting ($(echo "${left}" | wc -l | tr -d ' ') left, ${waited}s)"
    done
    (( waited >= NS_WAIT )) && echo "[WARN] namespaces still terminating after ${NS_WAIT}s"
else
    echo "[OK] no platform namespaces"
fi

waited=0
while (( waited < PV_WAIT )); do
    pvs="$(k get pv -o name 2>/dev/null | wc -l | tr -d ' ')"
    [[ "${pvs}" == "0" ]] && { echo "[OK] all PersistentVolumes released (volume disks deleted)"; exit 0; }
    sleep 10; waited=$((waited + 10))
    (( waited % 60 == 0 )) && echo "  ... ${pvs} PersistentVolume(s) still releasing (${waited}s)"
done
echo "[WARN] $(k get pv -o name 2>/dev/null | wc -l | tr -d ' ') PersistentVolume(s) remain -- post-destroy sweep/verify will report them"
exit 0
