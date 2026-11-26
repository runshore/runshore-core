kubectl api-resources --verbs=list --namespaced -o name | \
while read -r resource; do
    kubectl get "$resource" -n mysql --ignore-not-found 2>/dev/null
done
