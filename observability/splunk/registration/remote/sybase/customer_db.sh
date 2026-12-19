#!/usr/bin/env bash
# observability/splunk/registration/remote/sybase/customer_db.sh   (runshore-cdb-splunk)
# Registers a CUSTOMER SAP ASE database with Splunk: OpenTelemetry has no ASE receiver, so RunShore's small collector (FreeTDS tsql + curl, image runshore-ase-collector:1 built once in minikube) reads ASE's MDA tables every 60 s and sends metrics to Splunk's HEC.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/sp_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/splunk/registration/remote/lib/sp_customer.sh"
sp_inputs
ENGINE=sybase
IMG="${ASE_COLLECTOR_IMAGE:-runshore-ase-collector:1}"
CDIR="$R/observability/splunk/registration/remote/sybase/collector"
sp_begin "RunShore ASE collector (tsql)"
show "sudo k3s ctr -n k8s.io images ls -q | grep $IMG"
if sudo -n k3s ctr -n k8s.io images ls -q 2>/dev/null | grep -Fq "$IMG"; then pass "collector image $IMG is in the cluster"
else
  show "podman build + import into k3s containerd: $IMG   (alpine + freetds + curl; once)"
  _T="$(mktemp -d)"
  printf 'unqualified-search-registries = ["docker.io"]\nshort-name-mode = "permissive"\n' > "$_T/registries.conf"
  if sudo -n env CONTAINERS_REGISTRIES_CONF="$_T/registries.conf" podman build -q -t "docker.io/library/$IMG" "$CDIR" >/dev/null 2>&1 \
     && sudo -n podman save -o "$_T/img.tar" "docker.io/library/$IMG" >/dev/null 2>&1 \
     && sudo -n k3s ctr -n k8s.io images import "$_T/img.tar" >/dev/null 2>&1; then rm -rf "$_T"; pass "collector image $IMG built"
  else rm -rf "$_T"; fail "could not build the collector image $IMG"; finish; fi
fi
sp_ensure_index; sp_ensure_token; sp_secret
SCRIPT="$(sed 's/^/    /' "$CDIR/ase_collector.sh")"
sp_apply "$(sp_manifest "$IMG" "          imagePullPolicy: Never
          command: [\"bash\", \"/conf/ase_collector.sh\"]
          env:
            - {name: DB_HOST, value: \"${HOST}\"}
            - {name: DB_PORT, value: \"${CDB_PORT}\"}
            - {name: SPLUNK_HEC, value: \"${SP_HEC}\"}
            - {name: SPLUNK_INDEX, value: \"${INDEX}\"}
            - {name: RS_OWNER, value: \"${OWNER_TAG}\"}
            - {name: RS_CUSTOMER, value: \"${LABEL_CUSTOMER}\"}
            - {name: RS_DATABASE, value: \"${CDB_NAME}\"}" "  ase_collector.sh: |
${SCRIPT}")"
sp_verify
[ "$FAILS" -eq 0 ] && sp_state_write
finish
