cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" && \
NAMESPACE="mysql" && \
SECRET="pxc-db-secrets" && \
POD="$(kubectl get pods -n "${NAMESPACE}" \
  -l app.kubernetes.io/component=pxc \
  -o jsonpath='{.items[0].metadata.name}')" && \
USER="$(kubectl get secret "${SECRET}" -n "${NAMESPACE}" \
  -o jsonpath='{.data.MYSQL_USER}' 2>/dev/null | base64 --decode)" && \
PASSWORD="$(kubectl get secret "${SECRET}" -n "${NAMESPACE}" \
  -o jsonpath='{.data.MYSQL_PASSWORD}' 2>/dev/null | base64 --decode)" && \
echo "===== LIVE MYSQL DATABASES =====" && \
echo "Pod: ${POD}" && \
kubectl exec -n "${NAMESPACE}" "${POD}" -c pxc -- \
  mysql --protocol=socket \
  -u"${USER}" \
  -p"${PASSWORD}" \
  -Nse 'SELECT SCHEMA_NAME FROM information_schema.SCHEMATA ORDER BY SCHEMA_NAME;'
