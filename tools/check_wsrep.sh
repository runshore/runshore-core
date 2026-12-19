PW="$(kubectl get secret pxc-db-secrets -n mysql -o jsonpath='{.data.root}' | base64 -d)"
for i in 0 1 2; do echo "== pxc-db-pxc-$i =="; kubectl --request-timeout=15s exec -n mysql pxc-db-pxc-$i -c pxc -- env MYSQL_PWD="$PW" mysql -uroot -N -e "SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_local_state_comment','wsrep_cluster_status','wsrep_ready');"; done
