#!/usr/bin/env python3
"""cnpg-pin-v1: pin the CloudNativePG operator Helm chart (it was unpinned: every deploy took the newest release).
Usage: python3 edits.py <repo-root>. Skipped if applied; applied only if the anchor occurs once; else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); rel = "db-platform/postgres/deploy/kubernetes/deploy_cnpg_operator.sh"
p = root / rel; t = p.read_text(); marker = "runshore-cnpg-pin-v1"
if marker in t:
    print(f"  SKIP  {rel}: already applied"); print("EDITS=OK"); sys.exit(0)
edits = [
 ('#\n# Install / Upgrade operator\n#\nhelm upgrade --install cnpg \\\n    cnpg/cloudnative-pg \\\n    --namespace cnpg-system \\\n',
  '#\n# Install / Upgrade operator\n#\n'
  '# runshore-cnpg-pin-v1: pinned. Chart 0.29.2 = CloudNativePG 1.30.2, the version RunShore\'s PostgreSQL\n'
  '# backup, PITR, failover and replication tests ran on. CloudNativePG 1.32.0 removes the built-in\n'
  '# barmanObjectStore backups RunShore still uses, so never move this past the 1.31 line until PostgreSQL\n'
  '# backups run through the Barman Cloud Plugin. Override for a test: CNPG_CHART_VERSION=<chart> bash ...\n'
  'CNPG_CHART_VERSION="${CNPG_CHART_VERSION:-0.29.2}"\n'
  'echo "[INFO] CloudNativePG chart ${CNPG_CHART_VERSION}"\n'
  'helm upgrade --install cnpg \\\n    cnpg/cloudnative-pg \\\n    --version "${CNPG_CHART_VERSION}" \\\n    --namespace cnpg-system \\\n'),
]
for old, new in edits:
    n = t.count(old)
    if n != 1: print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
    t = t.replace(old, new)
p.write_text(t); print(f"  OK    {rel}"); print("EDITS=OK")
