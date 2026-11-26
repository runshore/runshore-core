apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBCluster
metadata:
  name: ${PXC_CLUSTER_NAME}
  namespace: ${MYSQL_NAMESPACE}
spec:
  crVersion: "${PXC_OPERATOR_VERSION}"
  secretsName: pxc-db-secrets
  unsafeFlags:
    tls: true
  tls:
    enabled: false
  pmm:
    enabled: false
    serverHost: ${PMM_SERVER_HOST}
    image: ${PMM_CLIENT_IMAGE}
  pxc:
    size: ${PXC_SIZE}
    image: ${PXC_IMAGE}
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
            storage: ${PXC_STORAGE}
  haproxy:
    enabled: true
    size: ${HAPROXY_SIZE}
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
      storageName: minio-backup
    storages:
      minio-backup:
        type: s3
        # Real field location per the CRD (kubectl explain
        # pxc.spec.backup.storages) -- resources is a sibling of s3/type
        # here, not nested under backup directly.
        resources:
          requests:
            memory: "1Gi"
            cpu: "500m"
          limits:
            memory: "2Gi"
            cpu: "1"
        s3:
          bucket: mysql-backups
          credentialsSecret: mysql-backup-minio-creds
          region: eu-west-2
          endpointUrl: http://minio.${MYSQL_NAMESPACE}.svc.cluster.local:9000
