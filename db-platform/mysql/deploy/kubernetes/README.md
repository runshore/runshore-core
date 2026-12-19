# MySQL Platform Bootstrap

This directory contains the operational bootstrap workflows for deploying Percona XtraDB Cluster into Kubernetes.

The deployment process evolved significantly over time.

Initially the environment started locally under Minikube before eventually moving into AWS with Terraform-provisioned infrastructure and EBS-backed storage.

The focus here was understanding:
- stateful Kubernetes workloads
- operator behaviour
- cluster bootstrap sequencing
- PMM integration
- storage orchestration
- readiness validation
- reconciliation troubleshooting

A major lesson during this phase was that successful deployment does not necessarily mean operational stability.

Many scripts in this section were introduced after repeated deployment failures and rebuild exercises.

## Scripts

### create_secrets.sh

Used to create supporting runtime assets or secrets.

```bash
./create_secrets.sh
```

### deploy_cluster.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_cluster.sh
```

### deploy_mysql.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_mysql.sh
```

### deploy_operator.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_operator.sh
```

### prepare_pxc.sh

Operational support script used during platform lifecycle workflows.

```bash
./prepare_pxc.sh
```

### render_manifest.sh

Operational support script used during platform lifecycle workflows.

```bash
./render_manifest.sh
```


---

## Operational Notes

This repository intentionally evolved through repeated deployment, teardown, troubleshooting and rebuild exercises.

Many scripts in this directory were created after operational failures exposed:
- manual workflow weaknesses
- reconciliation inconsistencies
- runtime drift
- deployment sequencing issues
- observability gaps

The objective throughout the platform journey has been operational understanding rather than simple deployment success.

---

## Future Direction

The platform is continuing to evolve toward:
- Ansible-driven configuration management
- GitOps workflows using ArgoCD
- expanded observability
- centralized logging
- CI/CD integration
- multi-environment promotion workflows
- production-grade platform lifecycle management

