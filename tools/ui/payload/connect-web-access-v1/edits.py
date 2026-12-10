#!/usr/bin/env python3
"""Exact-text edits for Connect > Open (PMM, Splunk, New Relic) and Lima ports (connect-web-access-v1).

Usage: python3 edits.py <repo-root>
Each edit: skipped if already applied; applied only if its anchor occurs exactly once;
otherwise the run stops with FAIL and nothing further is written.
"""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
results = []


def edit(rel, marker, old, new, count=1):
    p = root / rel
    text = p.read_text()
    if marker in text:
        results.append(f"  SKIP  {rel}: already applied ({marker!r})")
        return text, False
    n = text.count(old)
    if n != count:
        print(f"  FAIL  {rel}: anchor found {n} times, expected {count}:\n{old}")
        sys.exit(1)
    return text.replace(old, new), True


def write(rel, text, changed, what):
    if changed:
        (root / rel).write_text(text)
        results.append(f"  OK    {rel}: {what}")


# 1. Backend: register the Splunk endpoint next to PMM's
rel = "ui/backend/routes/register.go"
t, c = edit(rel, "RegisterSplunkWebAccess(r)",
            "\tRegisterPMMWebAccess(r)\n",
            "\tRegisterPMMWebAccess(r)\n\tRegisterSplunkWebAccess(r)\n")
write(rel, t, c, "registered POST /api/v1/splunk/web-access")

# 2. Backend: Connect info reports Splunk's tunnel status (like PMM's webAccess)
rel = "ui/backend/routes/connectioninfo.go"
t, c = edit(rel, "pmmWebAccessStatus(splunkWebAccessAddr)",
            '"webAccessManaged":   splunkManaged,\n',
            '"webAccessManaged":   splunkManaged,\n\t\t"webAccess": pmmWebAccessStatus(splunkWebAccessAddr),\n')
write(rel, t, c, "Splunk result includes webAccess status")

# 3. Frontend: one "Open" row for PMM, Splunk and New Relic (CONNECT_OPEN_V1)
rel = "ui/frontend/src/components/ConnectionInfoPanel.jsx"
p = root / rel
t = p.read_text()
if "CONNECT_OPEN_V1" in t:
    results.append(f"  SKIP  {rel}: already applied")
else:
    component = (Path(__file__).parent / "WebAccessRow.jsx").read_text()
    a, b = "// PMM_ACCESS_ADVICE_V2\n", "\nfunction CredentialRow("
    if t.count(a) != 1 or t.count(b) != 1 or t.index(a) > t.index(b):
        print(f"  FAIL  {rel}: PMM web access component not found as expected")
        sys.exit(1)
    t = t[:t.index(a)] + component.rstrip("\n") + "\n" + t[t.index(b):]

    if t.count("<PmmWebAccessRow\n") != 1:
        print(f"  FAIL  {rel}: PMM usage not found once")
        sys.exit(1)
    m = re.search(r"\n([ \t]*)<PmmWebAccessRow\n", t)
    ind = m.group(1)
    t = t.replace("<PmmWebAccessRow\n", f"<WebAccessRow\n{ind}  tool=\"pmm\"\n", 1)

    # Splunk: static "Managed by deployment lifecycle" row -> Open row
    m = re.search(
        r"\n([ \t]*)<Row\n[ \t]*label=\"Web Access\"\n[ \t]*value=\{\n[ \t]*info\.webAccessManaged === undefined\n"
        r"[\s\S]*?\"Managed by deployment lifecycle\"[\s\S]*?styles=\{styles\}\n[ \t]*/>\n", t)
    if not m:
        print(f"  FAIL  {rel}: Splunk Web Access row not found")
        sys.exit(1)
    ind = m.group(1)
    t = t[:m.start()] + (
        f"\n{ind}{{info.webAccessManaged ? (\n"
        f"{ind}  <WebAccessRow\n"
        f"{ind}    tool=\"splunk\"\n"
        f"{ind}    url={{info.webUI}}\n"
        f"{ind}    initialStatus={{info.webAccess}}\n"
        f"{ind}  />\n"
        f"{ind}) : (\n"
        f"{ind}  <Row\n"
        f"{ind}    label=\"Web Access\"\n"
        f"{ind}    value={{info.webAccessManaged === undefined ? undefined : \"Manual\"}}\n"
        f"{ind}    styles={{styles}}\n"
        f"{ind}  />\n"
        f"{ind})}}\n"
    ) + t[m.end():]

    # New Relic: Open row in the same place as PMM's (last row before the dashboards)
    anchor = "<DashboardRows dashboards={info.dashboards} styles={styles} />\n"
    if t.count(anchor) != 1:
        print(f"  FAIL  {rel}: DashboardRows anchor not found once")
        sys.exit(1)
    m = re.search(r"\n([ \t]*)" + re.escape(anchor), t)
    ind = m.group(1)
    t = t.replace(anchor,
        f"{{platform === \"newrelic\" && (\n"
        f"{ind}  <WebAccessRow tool=\"newrelic\" url={{info.webUI}} />\n"
        f"{ind})}}\n\n"
        f"{ind}" + anchor, 1)

    if "PmmWebAccessRow" in t:
        print(f"  FAIL  {rel}: PmmWebAccessRow still referenced")
        sys.exit(1)
    p.write_text(t)
    results.append(f"  OK    {rel}: one Open row for PMM, Splunk and New Relic")

# 3b. Backend: New Relic reports its web UI (US or EU) for the Open button
rel = "ui/backend/routes/connectioninfo.go"
t, c = edit(rel, '"webUI":       details["Web UI"]',
            '\t\t"namespace":   "newrelic",\n\t\t"env":         details,\n',
            '\t\t"namespace":   "newrelic",\n\t\t"webUI":       details["Web UI"],\n\t\t"env":         details,\n')
write(rel, t, c, "New Relic result includes webUI")

# 4. Mac installer: forward PMM and Splunk web ports to the Mac
rel = "scripts/install/macos_lima.sh"
t, c = edit(rel, '{"guestPort":18443,"hostPort":18443}',
            '{"guestPort":8080,"hostPort":8080},{"guestPortRange"',
            '{"guestPort":8080,"hostPort":8080},{"guestPort":18443,"hostPort":18443},'
            '{"guestPort":18000,"hostPort":18000},{"guestPortRange"')
write(rel, t, c, "new VMs forward 18443 (PMM) and 18000 (Splunk)")

t, c = edit(rel, "RESTART_FOR_PORTS",
            '            || fail "existing VM \'${VM}\' does not forward guest port ${port} to the same Mac port. '
            'Recreate/configure it deliberately, then retry."\n    done\nfi\n',
            '            || fail "existing VM \'${VM}\' does not forward guest port ${port} to the same Mac port. '
            'Recreate/configure it deliberately, then retry."\n    done\n'
            '    # PMM (18443) and Splunk (18000) web access: Connect > Start access forwards them\n'
            '    # inside the VM; Lima must pass them to the same Mac port. Added to an existing VM\n'
            '    # here (one backup kept), applied by restarting the VM. Only needed when the VM\n'
            '    # blocks other ports (guestPortRange ... ignore: true).\n'
            '    RESTART_FOR_PORTS=0\n'
            '    if grep -Eq \'^- guestPortRange:\' "${VM_CONFIG}"; then\n'
            '        for port in 18443 18000; do\n'
            '            grep -Eq "guestPort:[[:space:]]*${port}([[:space:]]|$)" "${VM_CONFIG}" && continue\n'
            '            [[ -f "${VM_CONFIG}.bak-ports" ]] || cp "${VM_CONFIG}" "${VM_CONFIG}.bak-ports"\n'
            '            awk -v p="${port}" \'/^- guestPortRange:/ && !d {print "- guestPort: " p; print "  hostPort: " p; d=1} {print}\' \\\n'
            '                "${VM_CONFIG}" > "${VM_CONFIG}.tmp" && mv "${VM_CONFIG}.tmp" "${VM_CONFIG}"\n'
            '            grep -Eq "guestPort:[[:space:]]*${port}([[:space:]]|$)" "${VM_CONFIG}" \\\n'
            '                || fail "could not add Lima port forward ${port} to ${VM_CONFIG}"\n'
            '            echo "[INFO] Added Lima port forward ${port} -> Mac ${port}"\n'
            '            RESTART_FOR_PORTS=1\n'
            '        done\n'
            '    fi\n'
            '    if [[ "${RESTART_FOR_PORTS}" == 1 && "$(limactl list --format \'{{.Status}}\' "${VM}" 2>/dev/null)" == Running ]]; then\n'
            '        echo "+ limactl stop ${VM}   (applies the new port forwards; started again below)"\n'
            '        limactl stop "${VM}"\n'
            '    fi\n'
            'fi\n')
write(rel, t, c, "existing VMs get 18443/18000 added (backup + restart)")

print("\n".join(results))
print("EDITS=OK")
