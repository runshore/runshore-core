# Azure AKS Stage 2

Adds executable AKS lifecycle entry points:

- `aks/bootstrap/deploy_aks.sh`
- `aks/validation/validate_aks.sh`
- `aks/destroy/destroy_aks.sh`

These consume the Stage 1 Terraform implementation and do not modify AWS or
existing repository orchestration files.
