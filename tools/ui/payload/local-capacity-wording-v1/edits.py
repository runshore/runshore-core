#!/usr/bin/env python3
"""local-capacity-wording-v1: neutral cluster wording in the deploy capacity warning (no 'Minikube').
Usage: python3 edits.py <repo-root>. Each edit: skipped if applied, applied only if its anchor occurs once, else FAIL."""
import json, sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
def edit(rel, pairs):
    p = root / rel; t = p.read_text(); changed = False
    for old, new in pairs:
        if new in t and old not in t: continue
        n = t.count(old)
        if n != 1: print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
        t = t.replace(old, new); changed = True
    if changed: p.write_text(t); out.append(f"  OK    {rel}")
    else: out.append(f"  SKIP  {rel}: already applied")
edit("ui/frontend/src/components/PipelineModal.jsx", [
    ("        Minikube size: <strong>", "        Cluster size: <strong>"),
    ("        If you have given Minikube more CPUs and memory, you can continue.",
     "        If you have given the cluster more CPUs and memory, you can continue."),
])
rel = "shared/config/local_capacity.json"; p = root / rel
d = json.loads(p.read_text())
new = "one database and one monitoring tool at a time on a local cluster with 6 CPUs and about 12–13 GB of memory"
if d.get("tested_baseline") == new: out.append(f"  SKIP  {rel}: already applied")
else:
    if "Minikube" not in d.get("tested_baseline", ""): print(f"  FAIL  {rel}: unexpected tested_baseline: {d.get('tested_baseline')}"); sys.exit(1)
    d["tested_baseline"] = new
    p.write_text(json.dumps(d, indent=2, ensure_ascii=False) + "\n"); out.append(f"  OK    {rel}")
print("\n".join(out)); print("EDITS=OK")
