cat <<EOF | kubectl apply -f -
apiVersion: postgresql.cnpg.io/v1
kind: Backup
metadata:
  name: platform-postgres-backup-$(date +%s)
  namespace: postgres
spec:
  cluster:
    name: platform-postgres
EOF
