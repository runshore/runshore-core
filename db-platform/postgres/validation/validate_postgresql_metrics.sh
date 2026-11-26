#!/usr/bin/env bash
set -euo pipefail

echo "======================================"
echo " VALIDATE NEW RELIC POSTGRES"
echo "======================================"

NS="newrelic"

echo "[STEP 1] Verify namespace"

kubectl get ns "${NS}"

echo
echo "[STEP 2] Verify New Relic pods"

kubectl get pods -n "${NS}"

echo
echo "[STEP 3] Verify integration ConfigMap"

kubectl get configmap \
newrelic-bundle-nrk8s-integrations-cfg \
-n "${NS}"

echo
echo "[STEP 4] Verify mounted postgres config"

POD=$(kubectl get pods -n "${NS}" \
| awk '/nrk8s-kubelet/ {print $1; exit}')

kubectl exec -n "${NS}" \
-c agent \
"${POD}" -- \
cat /etc/newrelic-infra/integrations.d/postgres-config.yml

echo
echo "[STEP 5] Verify PostgreSQL integration logs"

kubectl logs -n "${NS}" \
-c agent \
"${POD}" \
--tail=50 \
| grep -Ei 'postgres|nri-postgresql|health|metric|sample|error|failed' || true

echo
echo "[STEP 6] Verify PostgreSQL connectivity"

kubectl run pg-client-validation \
--rm -i \
--restart=Never \
-n "${NS}" \
--image=postgres:16 \
--env="PGPASSWORD=secret123" \
-- psql \
-h my-db-pg-primary.postgres.svc.cluster.local \
-p 5432 \
-U newrelic \
-d postgres \
-c '\conninfo'

echo
echo "[STEP 7] Verify metrics arrival hint"

echo "Check New Relic:"
echo "Metrics & Events -> postgres.*"

echo
echo "======================================"
echo " VALIDATION COMPLETE"
echo "======================================"
