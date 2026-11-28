aws eks describe-cluster \
  --region eu-west-2 \
  --name platform-eks-dev \
  --query cluster.status
