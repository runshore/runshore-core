#!/usr/bin/env python3
"""demo-monitor-v1: Monitor works for DEMO databases, and the feed is readable.
Usage: python3 edits.py <repo-root>. Each edit: skipped if applied, applied only if its anchor occurs once, else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []

def edit(rel, marker, old, new):
    p = root / rel; t = p.read_text()
    if marker in t:
        out.append(f"  SKIP  {rel}: already applied"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new)); out.append(f"  OK    {rel}")

# 1. Backend: Monitor answers for demo databases instead of 409
edit("ui/backend/routes/observe_customer_databases.go", "demoDBMonitor(c, name)",
     "\tif rec == nil && isDemoDBName(name) {\n",
     "\t// runshore-demo-monitor-v1: Monitor for demo databases reads their registrations (demo_db_monitor.go)\n"
     "\tif rec == nil && isDemoDBName(name) && action == \"monitor\" {\n\t\tdemoDBMonitor(c, name)\n\t\treturn\n\t}\n"
     "\tif rec == nil && isDemoDBName(name) {\n")

# 2. Diagnostics toolbar: solid background, so the log no longer shows through it
edit("ui/frontend/src/components/DiagnosticsView.jsx", 'background: "#1C1F27", display: "flex", flexDirection: "column", gap: "6px", paddingBottom',
     'position: "sticky", top: 0, zIndex: 2, background: "inherit", display: "flex", flexDirection: "column", gap: "6px", paddingBottom',
     'position: "sticky", top: 0, zIndex: 2, background: "#1C1F27", display: "flex", flexDirection: "column", gap: "6px", paddingBottom')

# 3. DEMO feed: room for the diagnostics toolbar and the log
edit("ui/frontend/src/App.jsx", "minHeight: '280px', overflowY: 'auto' }, // runshore-demo-monitor-v1",
     "  terminalStream: { ...styles.terminalStream, maxHeight: 'none', flex: '1 1 0', minHeight: '120px', overflowY: 'auto' },\n",
     "  terminalStream: { ...styles.terminalStream, maxHeight: 'none', flex: '1 1 0', minHeight: '280px', overflowY: 'auto' }, // runshore-demo-monitor-v1\n")

print("\n".join(out)); print("EDITS=OK")
