# New Relic Observability Bootstrap

New Relic was introduced to provide broader platform visibility beyond database-focused telemetry.

While PMM focused heavily on MySQL internals, New Relic provided:
- Kubernetes observability
- infrastructure telemetry
- workload visibility
- cluster-wide operational awareness

This section represents the evolution toward more complete observability across the platform stack.

## Scripts

### prepare_newrelic.sh

Operational support script used during platform lifecycle workflows.

```bash
./prepare_newrelic.sh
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

