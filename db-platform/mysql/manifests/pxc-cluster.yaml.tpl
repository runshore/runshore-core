apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBCluster
metadata:
  name: __PXC_CLUSTER_NAME__
  namespace: __MYSQL_NAMESPACE__
spec:
  crVersion: "__PXC_OPERATOR_VERSION__"
  secretsName: pxc-db-secrets
  unsafeFlags:
    tls: true
  tls:
    enabled: false

  pmm:
    enabled: false
    serverHost: __PMM_SERVER_HOST__
    image: __PMM_CLIENT_IMAGE__

  pxc:
    size: __PXC_SIZE__
    image: __PXC_IMAGE__
    autoRecovery: true
    affinity:
      antiAffinityTopologyKey: "none"
    resources:
      requests:
        memory: 1Gi
        cpu: 500m
      limits:
        memory: 2Gi
        cpu: 1
    volumeSpec:
      persistentVolumeClaim:
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: __PXC_STORAGE__

  haproxy:
    enabled: true
    size: __HAPROXY_SIZE__
    image: percona/haproxy:2.8.26
    readinessProbes:
      initialDelaySeconds: 30
      timeoutSeconds: 5
      periodSeconds: 5
      failureThreshold: 6
    livenessProbes:
      initialDelaySeconds: 120
      timeoutSeconds: 10
      periodSeconds: 30
      failureThreshold: 10
    affinity:
      antiAffinityTopologyKey: "none"
    resources:
      requests:
        memory: 256Mi
        cpu: 250m
      limits:
        memory: 512Mi
        cpu: 500m

  backup:
    image: percona/percona-xtrabackup:8.0.35-36.1
    pitr:
      enabled: true
      storageName: __BACKUP_STORAGE_NAME__

    storages:
__BACKUP_STORAGE_SPEC__
