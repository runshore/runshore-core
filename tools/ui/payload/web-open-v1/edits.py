#!/usr/bin/env python3
"""web-open-v1 (12 Dec 2026): the Open links to PMM and Splunk
  A. show the backend's error instead of opening a dead tab (runshore-web-open-v1)
  B. keep the port forward running through a RunShore restart (runshore-forward-own-unit-v1)
  C. point at the host RunShore was opened on, not always 127.0.0.1 (runshore-web-host-v1);
     RUNSHORE_WEB_ACCESS_ADDRESS (e.g. 0.0.0.0) lets the forward accept other machines; unset = as before.
Usage: python3 edits.py <repo-root> <payload-dir>. Each edit: skipped if already applied, applied only if
its anchor occurs exactly once, else FAIL (the runner restores every file)."""
import shutil, sys
from pathlib import Path
root = Path(sys.argv[1]); payload = Path(sys.argv[2]); out = []

def edit(rel, label, old, new):
    p = root / rel; t = p.read_text()
    if new in t:
        out.append(f"  SKIP  {rel}: {label} already applied"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: {label}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new, 1)); out.append(f"  OK    {rel}: {label}")

# ---- B: new helper ----
NEWLIB = "platform/lib/forward_unit.sh"
src = (payload / NEWLIB).read_text(); dst = root / NEWLIB
if dst.exists() and dst.read_text() == src:
    out.append(f"  SKIP  {NEWLIB}: already present")
elif dst.exists():
    print(f"  FAIL  {NEWLIB} exists with other content; not overwritten"); sys.exit(1)
else:
    shutil.copyfile(payload / NEWLIB, dst); out.append(f"  OK    {NEWLIB}: new helper")

# ---- B + C: PMM forward ----
PMM = "observability/pmm/deploy/kubernetes/web_access.sh"
edit(PMM, "own unit + optional address",
'''    KEEP_FORWARDING_CHECK_URL="https://127.0.0.1:${PMM_LOCAL_PORT}/" \\
    nohup bash "${ROOT_DIR}/platform/lib/keep_forwarding.sh" kubectl \\
        --context "${KUBE_CONTEXT}" \\
        -n "${PMM_NAMESPACE}" \\
        port-forward \\
        "svc/${PMM_SERVICE}" \\
        "${PMM_LOCAL_PORT}:${PMM_REMOTE_PORT}" \\
        > "${LOG_FILE}" 2>&1 < /dev/null &

    new_pid="$!"
''',
'''    # runshore-forward-own-unit-v1: started by the RunShore service, it gets its own systemd
    # unit (runshore-pmm-web-access), so a RunShore restart does not stop it.
    # runshore-web-host-v1: RUNSHORE_WEB_ACCESS_ADDRESS (e.g. 0.0.0.0) lets other machines
    # open PMM at this host's address; unset = this machine only, as before.
    # shellcheck disable=SC1091
    source "${ROOT_DIR}/platform/lib/forward_unit.sh"
    new_pid="$(KEEP_FORWARDING_CHECK_URL="https://127.0.0.1:${PMM_LOCAL_PORT}/" \\
        FORWARD_UNIT_ENV="KEEP_FORWARDING_CHECK_URL KEEP_FORWARDING_CHECK_EVERY" \\
        forward_unit_start runshore-pmm-web-access "${LOG_FILE}" -- \\
        bash "${ROOT_DIR}/platform/lib/keep_forwarding.sh" kubectl \\
        --context "${KUBE_CONTEXT}" \\
        -n "${PMM_NAMESPACE}" \\
        port-forward \\
        ${RUNSHORE_WEB_ACCESS_ADDRESS:+--address "${RUNSHORE_WEB_ACCESS_ADDRESS}"} \\
        "svc/${PMM_SERVICE}" \\
        "${PMM_LOCAL_PORT}:${PMM_REMOTE_PORT}")"
''')

# ---- B + C: Splunk forward ----
SPL = "observability/splunk/lib/web_access.sh"
edit(SPL, "own unit + optional address",
'''    KEEP_FORWARDING_CHECK_URL="http://localhost:${SPLUNK_WEB_LOCAL_PORT}/" \\
    nohup bash "${ROOT_DIR}/platform/lib/keep_forwarding.sh" kubectl port-forward \\
        -n "${SPLUNK_NAMESPACE}" \\
        "svc/${SPLUNK_WEB_SERVICE}" \\
        "${SPLUNK_WEB_LOCAL_PORT}:${SPLUNK_WEB_SERVICE_PORT}" \\
        > "${SPLUNK_WEB_LOG_FILE}" 2>&1 &

    local pid=$!
''',
'''    # runshore-forward-own-unit-v1: started by the RunShore service, it gets its own systemd
    # unit (runshore-splunk-web-access), so a RunShore restart does not stop it.
    # runshore-web-host-v1: RUNSHORE_WEB_ACCESS_ADDRESS (e.g. 0.0.0.0) lets other machines
    # open Splunk at this host's address; unset = this machine only, as before.
    # shellcheck disable=SC1091
    source "${ROOT_DIR}/platform/lib/forward_unit.sh"
    local pid
    pid="$(KEEP_FORWARDING_CHECK_URL="http://localhost:${SPLUNK_WEB_LOCAL_PORT}/" \\
        FORWARD_UNIT_ENV="KEEP_FORWARDING_CHECK_URL KEEP_FORWARDING_CHECK_EVERY" \\
        forward_unit_start runshore-splunk-web-access "${SPLUNK_WEB_LOG_FILE}" -- \\
        bash "${ROOT_DIR}/platform/lib/keep_forwarding.sh" kubectl port-forward \\
        -n "${SPLUNK_NAMESPACE}" \\
        ${RUNSHORE_WEB_ACCESS_ADDRESS:+--address "${RUNSHORE_WEB_ACCESS_ADDRESS}"} \\
        "svc/${SPLUNK_WEB_SERVICE}" \\
        "${SPLUNK_WEB_LOCAL_PORT}:${SPLUNK_WEB_SERVICE_PORT}")"
''')

# ---- C: shared helper in the UI ----
H = "ui/frontend/src/services/hosts.js"
edit(H, "onRunShoreHost",
'''export const BACKEND_ORIGIN = `http://${host}:8080`;
''',
'''export const BACKEND_ORIGIN = `http://${host}:8080`;

// runshore-web-host-v1 (12 Dec 2026): PMM (:18443) and Splunk (:18000) links point at the same
// host RunShore was opened from. Opened at 127.0.0.1 or localhost nothing changes; opened at a
// server's address (RunShore on its own machine) the link uses that address, not 127.0.0.1.
const LOOPBACK = new Set(["127.0.0.1", "localhost", "::1", "[::1]"]);
export function onRunShoreHost(url) {
  if (!url || LOOPBACK.has(raw)) return url;
  try {
    const u = new URL(url);
    if (!LOOPBACK.has(u.hostname)) return url;
    u.hostname = host;
    return u.toString();
  } catch {
    return url;
  }
}
''')

# ---- A + C: Connect's Open row and dashboard links ----
C = "ui/frontend/src/components/ConnectionInfoPanel.jsx"
edit(C, "import", 'import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api\n',
     'import { PROXY_ORIGIN, onRunShoreHost } from "../services/hosts"; // dbplat-same-host-api, runshore-web-host-v1\n')
edit(C, "target", '  const target = url || defaults.url;\n',
     '  const target = onRunShoreHost(url || defaults.url); // runshore-web-host-v1\n')
edit(C, "destination", '      const destination = data.url || target;\n',
     '      const destination = onRunShoreHost(data.url || target); // runshore-web-host-v1\n')
edit(C, "dashboard links", '<a href={d.url} target="_blank" rel="noreferrer"',
     '<a href={onRunShoreHost(d.url)} target="_blank" rel="noreferrer"')

# ---- A + C: Monitor's Open PMM / Open Splunk ----
O = "ui/frontend/src/components/observe/observeApi.js"
edit(O, "import", 'import { BACKEND_ORIGIN } from "../../services/hosts";\n',
     'import { BACKEND_ORIGIN, onRunShoreHost } from "../../services/hosts";\n')
edit(O, "open with errors",
'''// openPMM makes sure RunShore's PMM port forward is up, then opens a PMM page
// (path like "/graph/d/...") in a new tab.
export async function openPMM(path) {
  const tab = window.open("about:blank", "_blank");
  try {
    const response = await fetch(`${BACKEND_ORIGIN}/api/v1/pmm/web-access`, { method: "POST" });
    const data = await response.json().catch(() => ({}));
    const base = String(data.url || "https://127.0.0.1:18443/graph/login").replace(/\\/graph\\/login$/, "");
    if (tab) tab.location.href = `${base}${path}`;
    return data;
  } catch (error) {
    if (tab) tab.close();
    throw new Error(`PMM could not be opened (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
}
''',
'''// runshore-web-open-v1 (12 Dec 2026): make sure RunShore's port forward is up, then open the page.
// When the backend could not start the forward, the tab closes and its error is shown (it used to
// open anyway and show "refused to connect"). runshore-web-host-v1: the link uses RunShore's host.
async function openTunnelled(tool, endpoint, pageUrl) {
  const tab = window.open("about:blank", "_blank");
  try {
    const response = await fetch(`${BACKEND_ORIGIN}${endpoint}`, { method: "POST" });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || !data.ok) throw new Error(data.error || `HTTP ${response.status}`);
    const url = onRunShoreHost(pageUrl(data));
    if (tab) {
      tab.opener = null;
      tab.location.href = url;
    } else {
      window.open(url, "_blank", "noopener,noreferrer");
    }
    return data;
  } catch (error) {
    if (tab) tab.close();
    throw new Error(`${tool} could not be opened (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
}

// openPMM opens a PMM page (path like "/graph/d/...") in a new tab.
export const openPMM = (path) => openTunnelled("PMM", "/api/v1/pmm/web-access",
  (data) => `${String(data.url || "https://127.0.0.1:18443/graph/login").replace(/\\/graph\\/login$/, "")}${path}`);
// openSplunkPage opens a full Splunk Web address in a new tab.
export const openSplunkPage = (url) => openTunnelled("Splunk", "/api/v1/splunk/web-access", () => url);
''')

M = "ui/frontend/src/components/observe/MonitorPanel.jsx"
edit(M, "import", 'import { checkCustomerDatabaseMonitoring, listCustomerDatabases, openPMM } from "./observeApi";\n',
     'import { checkCustomerDatabaseMonitoring, listCustomerDatabases, openPMM, openSplunkPage } from "./observeApi";\n')
p = root / M; t = p.read_text()
NEWMARK = "  const openSplunk = () => openSplunkPage("
if NEWMARK in t:
    out.append(f"  SKIP  {M}: Open Splunk already applied")
else:
    lines = t.split("\n")
    hits = [i for i, l in enumerate(lines) if l.startswith("  const openSplunk = () => window.open(") and l.endswith(', "_blank", "noopener");')]
    if len(hits) != 1:
        print(f"  FAIL  {M}: Open Splunk line found {len(hits)} times"); sys.exit(1)
    l = lines[hits[0]]
    body = l[len("  const openSplunk = () => window.open("):-len(', "_blank", "noopener");')]
    lines[hits[0]] = ("  // runshore-web-open-v1: starts Splunk's port forward first (like Open PMM); errors show here\n"
                      f"{NEWMARK}{body}).catch((error) => setMessage(error.message));")
    p.write_text("\n".join(lines)); out.append(f"  OK    {M}: Open Splunk")

print("\n".join(out))
