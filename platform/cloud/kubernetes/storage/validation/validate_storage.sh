#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"

cd "$ROOT_DIR"

FAILURES=0

TEST_PVC_NAME="storage-validation-pvc"

TEST_POD_NAME="storage-validation-pod"

LOG_FILE="runtime/kubernetes/storage/logs/storage_validation.log"

exec > >(tee -a "$LOG_FILE") 2>&1

echo
echo "=================================================="
echo " STORAGE VALIDATION"
echo "=================================================="
echo

echo "[INFO] Validate StorageClass"
echo

kubectl get storageclass

echo
echo "[INFO] Validate EBS CSI controller"
echo

kubectl get pods -n kube-system | grep ebs

echo
echo "[INFO] Cleanup previous validation resources"
echo

kubectl delete pod "$TEST_POD_NAME" \
--ignore-not-found

kubectl delete pvc "$TEST_PVC_NAME" \
--ignore-not-found

sleep 10

echo
echo "[INFO] Create validation PVC"
echo

cat <<EOF2 | kubectl apply -f -
apiVersion: v1
kind: PersistentVolumeClaim

metadata:
  name: ${TEST_PVC_NAME}

spec:
  accessModes:
    - ReadWriteOnce

  storageClassName: gp3

  resources:
    requests:
      storage: 1Gi
EOF2

echo
echo "[INFO] Create validation pod"
echo

cat <<EOF3 | kubectl apply -f -
apiVersion: v1
kind: Pod

metadata:
  name: ${TEST_POD_NAME}

spec:
  containers:
  - name: validation

    image: busybox

    command:
      - sleep
      - "3600"

    volumeMounts:
    - mountPath: /data
      name: storage

  volumes:
  - name: storage

    persistentVolumeClaim:
      claimName: ${TEST_PVC_NAME}
EOF3

echo
echo "[INFO] Wait for PVC binding"
echo

ATTEMPTS=24

for ((i=1;i<=ATTEMPTS;i++))
do

    PVC_STATUS=$(kubectl get pvc "$TEST_PVC_NAME" \
    -o jsonpath='{.status.phase}')

    POD_STATUS=$(kubectl get pod "$TEST_POD_NAME" \
    -o jsonpath='{.status.phase}')

    echo "[INFO] Attempt $i | PVC=$PVC_STATUS | POD=$POD_STATUS"

    if [[ "$PVC_STATUS" == "Bound" ]]
    then

        echo
        echo "[OK] PVC successfully bound"

        break

    fi

    sleep 5

done

FINAL_STATUS=$(kubectl get pvc "$TEST_PVC_NAME" \
-o jsonpath='{.status.phase}')

if [[ "$FINAL_STATUS" != "Bound" ]]
then

    echo
    echo "[ERROR] PVC failed to bind"

    kubectl describe pvc "$TEST_PVC_NAME"

    kubectl describe pod "$TEST_POD_NAME"

    ((FAILURES++))

fi

echo
echo "[INFO] Cleanup validation resources"
echo

kubectl delete pod "$TEST_POD_NAME" \
--ignore-not-found

kubectl delete pvc "$TEST_PVC_NAME" \
--ignore-not-found

echo

if [[ "$FAILURES" -eq 0 ]]
then

    echo "[OK] Storage validation PASSED"

else

    echo "[ERROR] Storage validation FAILED"

    exit 1

fi

echo
