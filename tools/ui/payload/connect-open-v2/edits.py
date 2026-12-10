#!/usr/bin/env python3
"""connect-open-v2: exact-text edits on top of connect-web-access-v1.

1. Connect: one "Open" button row for PMM, Splunk and New Relic (CONNECT_OPEN_V1).
2. Backend: New Relic reports its web UI (US/EU) for the Open button.
3. Mac installer: Lima forwards every browser-facing RunShore port to the same Mac port:
   PMM 18443, Splunk 18000, WordPress 8088, IDURAR 3000 + API 8888, Django 8001,
   Customer Orders 8082.

Usage: python3 edits.py <repo-root>
Each edit: skipped if already applied; applied only if its anchor occurs exactly once;
otherwise FAIL (the caller restores every file).
"""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
here = Path(__file__).parent
results = []


def fail(msg):
    print(f"  FAIL  {msg}")
    sys.exit(1)


def replace_once(rel, text, old, new):
    n = text.count(old)
    if n != 1:
        fail(f"{rel}: anchor found {n} times, expected 1:\n{old}")
    return text.replace(old, new, 1)


# 1. Connect panel: one Open row for all three tools
rel = "ui/frontend/src/components/ConnectionInfoPanel.jsx"
p = root / rel
t = p.read_text()
if "CONNECT_OPEN_V1" in t:
    results.append(f"  SKIP  {rel}: already applied")
else:
    a = "// PMM_ACCESS_ADVICE_V2 (also Splunk: connect-web-access-v1 -- one row, endpoint/tool props)\n"
    b = "\nfunction CredentialRow("
    if t.count(a) != 1 or t.count(b) != 1 or t.index(a) > t.index(b):
        fail(f"{rel}: connect-web-access-v1 component not found (run v1 first)")
    t = t[:t.index(a)] + (here / "WebAccessRow.jsx").read_text().rstrip("\n") + "\n" + t[t.index(b):]

    # Splunk: the endpoint now comes from the tool name
    t, n = re.subn(r"\n[ \t]*endpoint=\"/api/v1/splunk/web-access\"", "", t)
    if n != 1:
        fail(f"{rel}: Splunk endpoint prop found {n} times, expected 1")

    # PMM: name the tool explicitly, like Splunk and New Relic
    t, n = re.subn(r"(\n[ \t]*<WebAccessRow\n)([ \t]*)(url=\{info\.webUI\}\n[ \t]*initialStatus=\{info\.webAccess\}\n[ \t]*/>)",
                   r'\1\2tool="pmm"\n\2\3', t)
    if n != 1:
        fail(f"{rel}: PMM WebAccessRow found {n} times, expected 1")

    # New Relic: Open row in the same place as PMM's (last row before the dashboards)
    anchor = "<DashboardRows dashboards={info.dashboards} styles={styles} />\n"
    if t.count(anchor) != 1:
        fail(f"{rel}: DashboardRows anchor found {t.count(anchor)} times")
    ind = re.search(r"\n([ \t]*)" + re.escape(anchor), t).group(1)
    t = t.replace(anchor,
                  f"{{platform === \"newrelic\" && (\n"
                  f"{ind}  <WebAccessRow tool=\"newrelic\" url={{info.webUI}} />\n"
                  f"{ind})}}\n\n{ind}" + anchor, 1)
    p.write_text(t)
    results.append(f"  OK    {rel}: one Open row for PMM, Splunk and New Relic")

# 2. Backend: New Relic webUI
rel = "ui/backend/routes/connectioninfo.go"
p = root / rel
t = p.read_text()
if 'details["Web UI"],' in t:
    results.append(f"  SKIP  {rel}: already applied")
else:
    m = re.search(r"\n([ \t]*)\"namespace\":([ \t]+)\"newrelic\",\n", t)
    if not m or len(re.findall(r"\"namespace\":[ \t]+\"newrelic\",\n", t)) != 1:
        fail(f"{rel}: New Relic namespace line not found once")
    t = t[:m.end()] + f"{m.group(1)}\"webUI\": details[\"Web UI\"],\n" + t[m.end():]
    p.write_text(t)
    results.append(f"  OK    {rel}: New Relic result includes webUI")

# 3. Mac installer: every browser-facing port
rel = "scripts/install/macos_lima.sh"
p = root / rel
t = p.read_text()
if '"guestPort":8082' in t:
    results.append(f"  SKIP  {rel}: already applied")
else:
    t = replace_once(rel, t,
                     '{"guestPort":18000,"hostPort":18000},{"guestPortRange"',
                     '{"guestPort":18000,"hostPort":18000},'
                     '{"guestPort":8088,"hostPort":8088},{"guestPort":3000,"hostPort":3000},'
                     '{"guestPort":8888,"hostPort":8888},{"guestPort":8001,"hostPort":8001},'
                     '{"guestPort":8082,"hostPort":8082},{"guestPortRange"')
    t = replace_once(rel, t,
                     "        for port in 18443 18000; do\n",
                     "        for port in 18443 18000 8088 3000 8888 8001 8082; do\n")
    t = replace_once(rel, t,
                     "    # PMM (18443) and Splunk (18000) web access: Connect > Start access forwards them\n"
                     "    # inside the VM; Lima must pass them to the same Mac port. Added to an existing VM\n",
                     "    # Browser-facing ports (connect-open-v2): PMM 18443, Splunk 18000 (Connect > Open),\n"
                     "    # WordPress 8088, IDURAR 3000 + API 8888, Django 8001, Customer Orders 8082 (Apps).\n"
                     "    # They listen inside the VM; Lima must pass them to the same Mac port. Added to an existing VM\n")
    p.write_text(t)
    results.append(f"  OK    {rel}: Lima forwards PMM, Splunk and all client-app ports")

print("\n".join(results))
print("EDITS=OK")
