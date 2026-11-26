# AWS EKS Terraform — live/dev

Terraform lifecycle for the Database Assessment Platform EKS development environment.

## Authentication

Uses the normal AWS CLI credential chain.

```bash
aws sts get-caller-identity
```

The expected development region is `eu-west-2`.

## Setup

```bash
./setup_terraform_env.sh
```

The setup script authenticates and validates Terraform but does not create resources.

## Lifecycle

```bash
terraform plan -out=eks.plan
terraform apply "eks.plan"
```

After deployment:

```bash
aws eks update-kubeconfig   --region eu-west-2   --name database-assessment-platform-eks

kubectl get nodes -o wide
```

Destroy:

```bash
terraform destroy
```
