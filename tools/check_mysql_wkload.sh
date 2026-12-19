kubectl --context lima-k8s-admin@lima-k8s \
  exec -n mysql pxc-db-pxc-0 -- \
  mysql -uroot -p"$(kubectl --context lima-k8s-admin@lima-k8s get secret pxc-db-secrets -n mysql -o jsonpath='{.data.root}' | base64 -d)" \
  -e "
SHOW GLOBAL STATUS
WHERE Variable_name IN (
  'Questions',
  'Com_select',
  'Com_insert',
  'Com_update',
  'Com_delete',
  'Threads_connected'
);
"

kubectl --context lima-k8s-admin@lima-k8s \
  exec -n mysql pxc-db-pxc-0 -- \
  mysql -uroot -p"$(kubectl --context lima-k8s-admin@lima-k8s get secret pxc-db-secrets -n mysql -o jsonpath='{.data.root}' | base64 -d)" \
  -D assessmentdb \
  -e "
SELECT
    table_name,
    table_rows
FROM information_schema.tables
WHERE table_schema = 'assessmentdb'
  AND table_name LIKE 'sbtest%'
ORDER BY table_name;
"
echo

kubectl --context lima-k8s-admin@lima-k8s \
  exec -n mysql pxc-db-pxc-0 -- \
  mysql -uroot -p"$(kubectl --context lima-k8s-admin@lima-k8s get secret pxc-db-secrets -n mysql -o jsonpath='{.data.root}' | base64 -d)" \
  -e "
SELECT
    ID,
    USER,
    HOST,
    DB,
    COMMAND,
    TIME,
    STATE,
    LEFT(INFO,120) AS INFO
FROM information_schema.processlist
WHERE DB = 'assessmentdb'
   OR INFO LIKE '%sbtest%'
ORDER BY TIME DESC;
"

echo;
kubectl --context lima-k8s-admin@lima-k8s \
  exec -n mysql mysql-sysbench-workload -- \
  sh -c 'pgrep -a sysbench || ps aux | grep "[s]ysbench"'
