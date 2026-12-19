apiVersion: postgresql.cnpg.io/v1
kind: Cluster
metadata:
  name: platform-postgres
  namespace: postgres
spec:
  instances: 3
  imageName: ghcr.io/cloudnative-pg/postgresql:17
  primaryUpdateStrategy: unsupervised
  # Give open connections (monitoring tools) 15s, then stop cleanly (default 180s)
  smartShutdownTimeout: 15
  ###########################################################################
  # POSTGRESQL CONFIGURATION
  ###########################################################################
  postgresql:
    shared_preload_libraries:
      - pg_stat_statements
      - pgaudit
    parameters:
      pg_stat_statements.max: "10000"
      pg_stat_statements.track: "all"
      pg_stat_statements.save: "on"
      pgaudit.log: "ddl, role"
      max_connections: "300"
  ###########################################################################
  # STORAGE
  ###########################################################################
  storage:
    size: 20Gi
  ###########################################################################
  # DATABASE BOOTSTRAP
  ###########################################################################
  bootstrap:
    initdb:
      database: appdb
      owner: appuser
  ###########################################################################
  # MONITORING
  ###########################################################################
  monitoring:
    enablePodMonitor: true
  ###########################################################################
  # BACKUP CONFIGURATION (Azure Blob Storage)
  ###########################################################################
  backup:
    retentionPolicy: "10d"
    barmanObjectStore:
      destinationPath: https://__STORAGE_ACCOUNT__.blob.core.windows.net/postgres-backups
      serverName: __SERVER_NAME__   # dbplat-pg-archive-identity: one per deployment (an archive must start empty)
      azureCredentials:
        storageAccount:
          name: azure-backup-creds
          key: STORAGE_ACCOUNT
        storageKey:
          name: azure-backup-creds
          key: STORAGE_KEY
      data:
        compression: gzip
      wal:
        compression: gzip
