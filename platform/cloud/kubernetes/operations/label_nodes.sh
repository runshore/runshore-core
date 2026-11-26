#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "=================================================="
echo " LABEL KUBERNETES NODES"
echo "=================================================="
echo

kubectl label node ip-10-0-1-77 workload=mysql --overwrite

kubectl label node ip-10-0-1-106 workload=mysql --overwrite

kubectl label node ip-10-0-1-137 workload=mysql --overwrite

kubectl label node ip-10-0-1-226 workload=observability --overwrite

echo
echo "=================================================="
echo " NODE LABELS"
echo "=================================================="
echo

kubectl get nodes --show-labels | egrep 'NAME|workload'

echo
echo "[OK] Node labeling complete"
