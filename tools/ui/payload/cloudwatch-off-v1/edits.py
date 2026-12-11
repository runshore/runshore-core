#!/usr/bin/env python3
"""cloudwatch-off-v1: CloudWatch is not offered until MariaDB on Amazon RDS (decision 10 Dec 2026).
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
# 1. "Choose observability" (one panel, every workspace): no CloudWatch
edit("ui/frontend/src/components/ObservabilityOperationsPanel.jsx", "runshore-cloudwatch-off-v1",
     'const OBSERVABILITY_OPTIONS = ["PMM", "NEWRELIC", "SPLUNK", "CLOUDWATCH"];',
     '// runshore-cloudwatch-off-v1: CloudWatch is not offered until MariaDB on Amazon RDS; its code stays in observability/cloudwatch.\n'
     'const OBSERVABILITY_OPTIONS = ["PMM", "NEWRELIC", "SPLUNK"];')
# 2. Ask AI's platform facts: say it is not offered, instead of "experimental"
edit("ui/backend/ai/platform_facts.go", "CloudWatch is not offered yet",
     "CloudWatch is AWS-only and experimental.",
     "CloudWatch is not offered yet: it will come with MariaDB on Amazon RDS.")
print("\n".join(out)); print("EDITS=OK")
