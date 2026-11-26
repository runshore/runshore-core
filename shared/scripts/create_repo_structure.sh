#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="${1:-platform-engineering}"

mkdir -p "$REPO_ROOT"
cd "$REPO_ROOT"

echo "[INFO] Creating repository structure"

mkdir -p \
terraform/{modules,live,state,scripts} \
terraform/modules/{aws-vpc,aws-ec2-k8s,aws-iam,aws-security,aws-s3-backups,aws-monitoring} \
terraform/live/dev \
\
kubernetes/{bootstrap,networking,storage,security,operators,clusters} \
kubernetes/bootstrap/kubeadm \
kubernetes/networking/{calico,ingress-nginx} \
kubernetes/storage/ebs-csi \
\
databases/{mysql,postgres,mongodb} \
\
observability/{pmm,newrelic,splunk,prometheus,grafana,loki} \
\
infrastructure kubernetes observability databases runtime shared \
\
shared/{bashlib,env,templates} \
\
scripts/bootstrap \
\
runtime/{inventory,logs,state,rendered} \
\
docs

cat <<EOF > .gitignore
*.tfstate
*.tfstate.*
.terraform/
*.log
runtime/
secrets/
.env
EOF

cat <<EOF > README.md
# Platform Engineering Repository

Production-style AWS Kubernetes platform repository.
EOF

find . -type d -exec touch {}/.gitkeep \;

echo "[OK] Repository structure created"
