kubectl logs -n newrelic \
-c agent \
$(kubectl get pods -n newrelic | awk '/nrk8s-kubelet/{print $1; exit}') \
| grep -Ei 'postgres|nri-postgresql|sample|entity|publish|metric|error|failed'
