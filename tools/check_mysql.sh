kubectl --context lima-k8s-admin@lima-k8s \
  exec -n mysql pxc-db-pxc-0 -- \
  mysql \
  -h 127.0.0.1 \
  -P 3306 \
  -uroot \
  -p"$(kubectl --context lima-k8s-admin@lima-k8s get secret pxc-db-secrets -n mysql -o jsonpath='{.data.root}' | base64 -d)" \
  -e "
SELECT @@hostname;
SHOW STATUS LIKE 'wsrep_local_state_comment';
SHOW STATUS LIKE 'wsrep_cluster_status';
SHOW STATUS LIKE 'wsrep_ready';
SHOW STATUS LIKE 'wsrep_cluster_size';
"
