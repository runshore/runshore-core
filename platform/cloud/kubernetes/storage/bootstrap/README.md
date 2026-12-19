# Kubernetes Storage Bootstrap

Storage became a major operational focus once stateful workloads were introduced into the platform.

This section primarily evolved around:
- EBS CSI integration
- gp3 storage provisioning
- PVC lifecycle behaviour
- stateful recovery validation
- Kubernetes storage orchestration

Several issues encountered here included:
- pending PVCs
- storageclass inconsistencies
- volume attachment timing
- storage reconciliation behaviour

This section became critical once backups, restores and PITR workflows were introduced.

## Scripts

### deploy_ebs_csi.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_ebs_csi.sh
```

### deploy_storage.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_storage.sh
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

