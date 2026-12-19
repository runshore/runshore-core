#!/usr/bin/env bash
set -Eeuo pipefail

reset
kubectl run splunk-search-test \
  -n splunk \
  --rm -i \
  --restart=Never \
  --image=curlimages/curl:8.10.1 \
  --env="SPLUNK_PASSWORD=$(kubectl get secret splunk-splunk-secret -n splunk -o jsonpath='{.data.password}' | base64 -d)" \
  --command -- \
  sh -c '
    curl -sk \
      -u "admin:${SPLUNK_PASSWORD}" \
      "https://splunk-s1-standalone-service.splunk.svc.cluster.local:8089/services/search/jobs/export" \
      --data-urlencode "search=search index=main sourcetype=\"mongodb:mongod\" | head 20" \
      --data-urlencode "output_mode=json"
  '
