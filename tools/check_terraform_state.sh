terraform -chdir=platform/cloud/aws/eks/terraform/live/dev state list

terraform -chdir=platform/cloud/aws/eks/terraform/live/dev output

aws s3 ls --recursive "s3://$(aws s3 ls | awk '/dbplat-tfstate/{print $3}')"
