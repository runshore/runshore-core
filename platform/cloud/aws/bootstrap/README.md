# AWS Infrastructure Bootstrap

This section represents the transition from local Kubernetes labs into cloud-hosted infrastructure running in AWS.

Terraform was introduced to eliminate manual infrastructure provisioning and move toward deterministic infrastructure lifecycle management.

The objective was creating:
- reproducible EC2 infrastructure
- automated Kubernetes node provisioning
- deterministic cluster rebuilds
- runtime inventory generation
- repeatable deployment workflows

Operational issues encountered during this phase included:
- kubeadm certificate mismatches
- stale kubeconfig drift
- containerd configuration issues
- Kubernetes networking problems
- worker node reconciliation timing
- DiskPressure conditions

This section reflects the beginning of Infrastructure-as-Code driven platform engineering workflows.

## Scripts

### deploy_infrastructure.sh

Used to deploy or bootstrap part of the platform stack.

```bash
./deploy_infrastructure.sh
```

### generate_inventory.sh

Operational support script used during platform lifecycle workflows.

```bash
./generate_inventory.sh
```

### generate_ssh_key.sh

Operational support script used during platform lifecycle workflows.

```bash
./generate_ssh_key.sh
```

### terraform_apply.sh

Operational support script used during platform lifecycle workflows.

```bash
./terraform_apply.sh
```

### wait_for_ec2.sh

Operational support script used during platform lifecycle workflows.

```bash
./wait_for_ec2.sh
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

