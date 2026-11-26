kubectl get nodes \
-o custom-columns=NODE:.metadata.name,IP:.status.addresses[0].address,LABEL:.metadata.labels.workload
