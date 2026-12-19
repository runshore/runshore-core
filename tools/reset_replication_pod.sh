kubectl -n mysql delete statefulset mysql-async-replica --ignore-not-found
kubectl -n mysql delete service mysql-async-replica --ignore-not-found
kubectl -n mysql delete secret mysql-async-replica-secret --ignore-not-found
kubectl -n mysql delete pvc mysql-data-mysql-async-replica-0 --ignore-not-found
kubectl get pods,pvc -n mysql
