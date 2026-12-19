#!/usr/bin/env bash
# inhouse/server/sybase/server.sh   (runshore-inhouse-v3a): a customer's SAP ASE 16.1 server (DEMO's image sybase-ase-installed). Local only.
# Usage: server.sh create|stop|start|drop   (inputs and output: ../lib/srv.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in create|stop|start|drop) ;; *) echo "usage: $0 create|stop|start|drop"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/server/lib/srv.sh"
srv_inputs
srv_lifecycle
[ "$SRV_VERSION" = 16.1 ] && pass "SAP ASE 16.1" || { fail "version $SRV_VERSION is not offered (16.1)"; finish; }
[ "${IMP_SCOPE:-kubernetes}" = kubernetes ] || { fail "SAP ASE servers are local only (ASE is not offered on AWS, Azure or GCP)"; finish; }
imp_cluster; imp_secret
case "${IMP_KUBE_CONTEXT:-k3s}" in
  k3s*)
    show "sudo k3s ctr -n k8s.io images ls -q | grep sybase-ase-installed"
    sudo -n k3s ctr -n k8s.io images ls -q 2>/dev/null | grep -q 'sybase-ase-installed' && pass "image sybase-ase-installed is in the cluster" || { fail "image sybase-ase-installed is not in the cluster: deploy Sybase once in DEMO (it builds the image)"; finish; } ;;
  *) warn "image sybase-ase-installed checked only on k3s; on ${IMP_KUBE_CONTEXT} the pod reports it if it is missing" ;;
esac
imp_apply "$(imp_sts "sybase-ase-installed:latest" 5000 /opt/sap/data "          command: [/bin/bash, -c]
          args:
            - |
              set -e
              sed -i \"s/sybase-image-builder/\$(hostname)/g\" /opt/sap/interfaces
              RUN=/opt/sap/ASE-16_1/install/RUN_SYBASE
              sed -E -i 's#-c[^[:space:]\\\\]*SYBASE\\.cfg#-c/opt/sap/data/SYBASE.cfg#' \"\$RUN\"
              exec \"\$RUN\"
          readinessProbe: {tcpSocket: {port: 5000}, initialDelaySeconds: 30, periodSeconds: 10}" "      initContainers:
        - name: seed
          image: sybase-ase-installed:latest
          imagePullPolicy: IfNotPresent
          command: [/bin/bash, -c, '[ -f /seed/master.dat ] || { cp -a /opt/sap/data/. /seed/; cp -a /opt/sap/ASE-16_1/SYBASE.cfg /seed/; }; chown -R sybase:sybase /seed']
          volumeMounts: [{name: data, mountPath: /seed}]")"
srv_ready 5000
finish
