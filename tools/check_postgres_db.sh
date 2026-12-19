cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" && \
NAMESPACE="postgres" && \
CLUSTER="platform-postgres" && \
POD="$(kubectl get pods -n "${NAMESPACE}" \
  -l cnpg.io/cluster="${CLUSTER}" \
  -o jsonpath='{.items[0].metadata.name}')" && \
USER="$(kubectl get secret platform-postgres-app -n "${NAMESPACE}" \
  -o jsonpath='{.data.username}' 2>/dev/null | base64 --decode)" && \
PASSWORD="$(kubectl get secret platform-postgres-app -n "${NAMESPACE}" \
  -o jsonpath='{.data.password}' 2>/dev/null | base64 --decode)" && \
echo "===== LIVE POSTGRESQL DATABASES =====" && \
echo "Pod: ${POD}" && \
kubectl exec -n "${NAMESPACE}" "${POD}" -c postgres -- \
  env PGPASSWORD="${PASSWORD}" \
  psql -U "${USER}" -d postgres -Atc \
  'SELECT datname FROM pg_database WHERE datallowconn = true ORDER BY datname;'
