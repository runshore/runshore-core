#!/usr/bin/env python3
"""barman-plugin-v1: deploy cert-manager + Barman Cloud Plugin with the operator; remove the plugin on destroy-all.
Usage: python3 edits.py <repo-root>. Each edit: skipped if applied, applied only if its anchor occurs once, else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
def edit(rel, marker, old, new):
    p = root / rel; t = p.read_text()
    if marker in t: out.append(f"  SKIP  {rel}: already applied"); return
    n = t.count(old)
    if n != 1: print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new)); out.append(f"  OK    {rel}")
K = "db-platform/postgres/deploy/kubernetes/"
edit(K + "deploy_cnpg_operator.sh", "runshore-barman-plugin-v1",
     'echo "[PASS] CloudNativePG Operator is Ready."\n',
     'echo "[PASS] CloudNativePG Operator is Ready."\n\n'
     '# runshore-barman-plugin-v1: the Barman Cloud Plugin (and cert-manager) replace the built-in\n'
     '# barmanObjectStore backups that CloudNativePG 1.32.0 removes. Same components on every scope.\n'
     'bash "${SCRIPT_DIR}/deploy_barman_cloud_plugin.sh"\n')
edit(K + "destroy-all.sh", "runshore-barman-plugin-v1",
     'echo "[STEP 3] Remove CloudNativePG operator"\n',
     'echo "[STEP 3] Remove CloudNativePG operator"\n'
     '# runshore-barman-plugin-v1: the Barman Cloud Plugin lives next to the operator; remove it first.\n'
     '# cert-manager is a cluster-wide service other tools can use, so it is kept.\n'
     'if helm status barman-cloud -n "${CNPG_NAMESPACE}" >/dev/null 2>&1\nthen\n'
     '    echo "[INFO] Uninstalling Helm release barman-cloud (namespace ${CNPG_NAMESPACE})"\n'
     '    helm uninstall barman-cloud -n "${CNPG_NAMESPACE}"\nelse\n'
     '    echo "[OK] Barman Cloud Plugin Helm release not present"\nfi\n')
print("\n".join(out)); print("EDITS=OK")
