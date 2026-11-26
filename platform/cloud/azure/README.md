# AZURE Platform

## Status

Framework present. Provisioning implementation is intentionally a placeholder.

## Contract

- `bootstrap/deploy.sh` — provider deployment entry point
- `bootstrap/validate.sh` — prerequisites/authentication/framework validation
- `bootstrap/destroy.sh` — provider teardown entry point
- `aks/bootstrap/deploy_aks.sh` — managed Kubernetes deployment entry point
- `aks/validation/validate_aks.sh` — managed Kubernetes validation
- `aks/destroy/destroy_aks.sh` — managed Kubernetes teardown
- `aks/terraform/live/dev/` — Terraform provider framework

Placeholder scripts fail safely with `[NOT IMPLEMENTED]` and never provision or destroy resources.
