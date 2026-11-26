# Kubernetes Bootstrap

This area contains the operational scripts used to bootstrap and manage the Kubernetes control plane and worker node lifecycle.

The environment evolved from local Minikube testing into a multi-node AWS Kubernetes cluster.

The focus here became:
- kubeadm orchestration
- deterministic bootstrap
- cluster convergence
- node joining automation
- readiness validation
- networking configuration
- runtime inventory management

A large amount of operational learning came from repeatedly destroying and rebuilding the cluster to validate reproducibility and recovery behaviour.

## Scripts

### bootstrap_control_plane.sh

Operational support script used during platform lifecycle workflows.

```bash
./bootstrap_control_plane.sh
```

### deploy_kubernetes.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_kubernetes.sh
```

### fetch_kubeconfig.sh

Operational support script used during platform lifecycle workflows.

```bash
./fetch_kubeconfig.sh
```

### join_workers.sh

Operational support script used during platform lifecycle workflows.

```bash
./join_workers.sh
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

