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
  # BACKUP CONFIGURATION
  ###########################################################################
  backup:
    retentionPolicy: "10d"
    barmanObjectStore:
      destinationPath: s3://__BACKUP_BUCKET__/postgresql
      serverName: __SERVER_NAME__   # dbplat-pg-archive-identity: one per deployment (an archive must start empty)
      endpointURL: https://s3.__BACKUP_REGION__.amazonaws.com
      s3Credentials:
        accessKeyId:
          name: s3-backup-creds
          key: ACCESS_KEY_ID
        secretAccessKey:
          name: s3-backup-creds
          key: ACCESS_SECRET_KEY
      data:
        compression: gzip
      wal:
        compression: gzip
