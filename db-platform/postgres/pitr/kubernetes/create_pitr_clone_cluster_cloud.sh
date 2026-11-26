#!/usr/bin/env bash
#
# CREATE PITR CLONE CLUSTER (Kubernetes / CNPG) — AWS S3 / Azure Blob
#
# Creates a NEW cluster platform-postgres-pitr and recovers it to the given
# time from the SAME backup store the live platform-postgres cluster writes
# to. The store (path, endpoint, credentials Secret) is read from the live
# cluster's own spec.backup.barmanObjectStore, so whatever DEPLOY configured
# (S3 bucket + s3-backup-creds, Azure storage + azure-backup-creds) is used
# as-is -- no second copy of bucket names or keys to drift.
#
# The clone has no backup section: it never writes to the source's store.
# NON-DESTRUCTIVE: platform-postgres is never touched.
#
set -Eeuo pipefail

RECOVERY_TIMESTAMP="${1:?Usage: $0 <recovery-timestamp-UTC e.g. 2026-08-16 07:05:05.520850+00>}"

NAMESPACE="postgres"
SOURCE_CLUSTER_NAME="platform-postgres"
PITR_CLUSTER_NAME="platform-postgres-pitr"

echo "=================================================="
echo " CREATE PITR CLONE CLUSTER"
echo "=================================================="
echo
echo "Recovery timestamp (UTC): ${RECOVERY_TIMESTAMP}"
echo "Source cluster:           ${SOURCE_CLUSTER_NAME}"
echo "Recovery cluster:         ${PITR_CLUSTER_NAME}"
echo

###############################################################################
# STEP 1 — Read the live cluster's backup store
###############################################################################

echo "[STEP 1] Read the source cluster's backup store"
echo

SOURCE_JSON="$(kubectl get cluster "${SOURCE_CLUSTER_NAME}" -n "${NAMESPACE}" -o json)" || {
    echo "[ERROR] Source cluster ${SOURCE_CLUSTER_NAME} not found in namespace ${NAMESPACE}."
    exit 1
}

CLONE_JSON="$(printf '%s' "${SOURCE_JSON}" | python3 -c '
import json, sys
src = json.load(sys.stdin)
name, clone, target = sys.argv[1], sys.argv[2], sys.argv[3]
spec = src.get("spec", {})
store = (spec.get("backup") or {}).get("barmanObjectStore")
if not store or not store.get("destinationPath"):
    sys.exit("[ERROR] " + name + " has no spec.backup.barmanObjectStore -- backups are not configured, PITR is not possible")
store = dict(store)
store["serverName"] = store.get("serverName") or name     # where the source archives: <path>/<serverName>/
storage = {k: v for k, v in (spec.get("storage") or {"size": "20Gi"}).items() if k in ("size", "storageClass")}
out = {
  "apiVersion": "postgresql.cnpg.io/v1", "kind": "Cluster",
  "metadata": {"name": clone, "namespace": src["metadata"]["namespace"]},
  "spec": {
    "imageName": spec.get("imageName", "ghcr.io/cloudnative-pg/postgresql:17"),
    "instances": 1,
    "storage": storage,
    "bootstrap": {"recovery": {"source": name + "-source", "recoveryTarget": {"targetTime": target}}},
    "externalClusters": [{"name": name + "-source", "barmanObjectStore": store}],
    "monitoring": {"enablePodMonitor": True},
  },
}
print(json.dumps(out, indent=2))
' "${SOURCE_CLUSTER_NAME}" "${PITR_CLUSTER_NAME}" "${RECOVERY_TIMESTAMP}")" || exit 1

DESTINATION_PATH="$(printf '%s' "${CLONE_JSON}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["spec"]["externalClusters"][0]["barmanObjectStore"]["destinationPath"])')"
CRED_SECRETS="$(printf '%s' "${CLONE_JSON}" | python3 -c '
import json, sys
s = json.load(sys.stdin)["spec"]["externalClusters"][0]["barmanObjectStore"]
names = set()
def walk(o):
    if isinstance(o, dict):
        if "name" in o and "key" in o: names.add(o["name"])
        for v in o.values(): walk(v)
walk({k: v for k, v in s.items() if k.endswith("Credentials")})
print(" ".join(sorted(names)))
')"

echo "[OK] Backup repository: ${DESTINATION_PATH}"
for S in ${CRED_SECRETS}; do
    kubectl get secret "${S}" -n "${NAMESPACE}" >/dev/null 2>&1 || {
        echo "[ERROR] Credential Secret ${S} (used by the live backups) not found in ${NAMESPACE}."
        exit 1
    }
    echo "[OK] Credential Secret exists: ${S}"
done

###############################################################################
# STEP 2 — Confirm a completed backup exists
###############################################################################

echo
echo "[STEP 2] Confirm completed backup exists for the source cluster"
echo

COMPLETED_BACKUPS="$(
    kubectl get backup -n "${NAMESPACE}" \
        -o jsonpath='{range .items[?(@.status.phase=="completed")]}{.metadata.name}{"\n"}{end}' \
        2>/dev/null || true
)"
if [[ -z "${COMPLETED_BACKUPS}" ]]; then
    echo "[ERROR] No completed Backup resources found in namespace ${NAMESPACE}."
    echo "[ERROR] A PITR clone requires at least one completed backup."
    exit 1
fi
echo "[OK] $(printf '%s\n' "${COMPLETED_BACKUPS}" | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ') completed backup(s) found:"
printf '%s\n' "${COMPLETED_BACKUPS}"

###############################################################################
# STEP 3 — Create PITR clone cluster
###############################################################################

echo
echo "[STEP 3] Create PITR clone cluster"
echo

printf '%s' "${CLONE_JSON}" | kubectl apply -f -
echo
echo "[OK] PITR clone submitted"

###############################################################################
# STEP 4 — Wait for clone readiness
###############################################################################

echo
echo "[STEP 4] Wait for clone readiness"
echo

kubectl wait --for=condition=Ready "cluster/${PITR_CLUSTER_NAME}" -n "${NAMESPACE}" --timeout=1800s
echo
echo "[OK] PITR clone ready"

###############################################################################
# STEP 5 — Display cluster state
###############################################################################

echo
echo "[STEP 5] Display cluster state"
echo
kubectl get pods -n "${NAMESPACE}" -l "cnpg.io/cluster=${PITR_CLUSTER_NAME}"

echo
echo "=================================================="
echo " PITR CLONE CLUSTER READY"
echo "=================================================="
echo
echo "[INFO] Original ${SOURCE_CLUSTER_NAME} cluster was never touched."
echo "[INFO] Recovery source: ${DESTINATION_PATH}"
echo "[INFO] Clean up when done:"
echo "       kubectl delete cluster ${PITR_CLUSTER_NAME} -n ${NAMESPACE}"
echo
