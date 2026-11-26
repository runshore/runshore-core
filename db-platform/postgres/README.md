# PostgreSQL Platform

CloudNativePG-based PostgreSQL platform running on Kubernetes.

## Platform Capabilities

- Deploy PostgreSQL clusters
- Configure monitoring users
- Configure WAL archiving
- Configure object storage backups
- Validate platform health
- Validate backup execution
- Restore PostgreSQL clusters
- Validate recovery operations
- Destroy and rebuild platform

## Structure

bootstrap/
validation/
backup/
restore/
destroy/
manifests/
architecture/
evidence/

## Technology

- PostgreSQL
- CloudNativePG
- Kubernetes
- AWS
- S3
- IAM / IRSA
- New Relic

## Recovery

- Backup Validation
- Restore Validation
- PITR Foundation
