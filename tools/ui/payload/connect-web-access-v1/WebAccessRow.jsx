// CONNECT_OPEN_V1 (was PMM_ACCESS_ADVICE_V2): one "Open" row for every
// observability tool in Connect -- PMM, Splunk and New Relic look and behave
// the same.
// PMM and Splunk run inside the cluster; the browser reaches them through a
// local tunnel (PMM 127.0.0.1:18443, Splunk localhost:18000) that can stop
// (sleep, network blip, VM or backend restart). Open first asks the backend to
// make sure the tunnel is up -- it is started again if it stopped -- then
// opens the tool in a new tab. New Relic is a cloud service: Open goes
// straight to its web UI (US or EU region).
// The tab is opened at the click and pointed at the tool once the tunnel is
// ready, so the browser does not block it as an unrequested pop-up.
const WEB_ACCESS_DEFAULTS = {
  pmm: { url: "https://127.0.0.1:18443/graph/login", endpoint: "/api/v1/pmm/web-access" },
  splunk: { url: "http://localhost:18000/", endpoint: "/api/v1/splunk/web-access" },
  newrelic: { url: "https://one.newrelic.com", endpoint: "" },
};

function WebAccessRow({ tool = "pmm", url, initialStatus }) {
  const defaults = WEB_ACCESS_DEFAULTS[tool] || WEB_ACCESS_DEFAULTS.pmm;
  const target = url || defaults.url;
  const tunnelled = Boolean(defaults.endpoint);
  const [status, setStatus] = useState(initialStatus || "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function openTool() {
    setError("");
    if (!tunnelled) {
      window.open(target, "_blank", "noopener,noreferrer");
      return;
    }
    const tab = window.open("", "_blank");
    setBusy(true);
    try {
      const response = await fetch(defaults.endpoint, {
        method: "POST",
      });
      const data = await response.json().catch(() => ({}));
      if (!response.ok || !data.ok) {
        throw new Error(data.error || `HTTP ${response.status}`);
      }
      setStatus(data.status || "RUNNING");
      const destination = data.url || target;
      if (tab) {
        tab.opener = null;
        tab.location.href = destination;
      } else {
        window.open(destination, "_blank", "noopener,noreferrer");
      }
    } catch (err) {
      if (tab) {
        tab.close();
      }
      setStatus("STOPPED");
      setError(err.message || String(err));
    } finally {
      setBusy(false);
    }
  }

  const running = status === "RUNNING";

  return (
    <div style={{ padding: "3px 0", fontSize: "10px" }}>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          gap: "24px",
        }}
      >
        <span style={{ color: "#A4AAB3" }}>Web Access</span>
        <span style={{ display: "flex", alignItems: "center", gap: "8px" }}>
          {tunnelled && status && (
            <span style={{ color: running ? "#10B981" : "#F59E0B" }}>
              {running ? "Tunnel running" : "Tunnel stopped"}
            </span>
          )}
          {!tunnelled && <span style={{ color: "#A4AAB3" }}>Cloud service</span>}
          <button
            type="button"
            disabled={busy}
            onClick={openTool}
            title={`Open ${target}`}
            style={{
              border: "1px solid #A4AAB3",
              background: "transparent",
              color: "#3B82F6",
              borderRadius: "4px",
              padding: "2px 7px",
              cursor: busy ? "wait" : "pointer",
              fontSize: "10px",
            }}
          >
            {busy ? "Opening…" : "Open"}
          </button>
        </span>
      </div>
      {!error && (
        <div style={{ color: "#D4D8DD", textAlign: "right", marginTop: "4px", lineHeight: 1.6 }}>
          {target}
          <br />
          {tool === "newrelic" ? (
            "Sign in with your New Relic account"
          ) : (
            <>
              User <b>admin</b> · password: Show (above)
            </>
          )}
          {tool === "pmm" && (
            <>
              <br />
              Accept the browser&apos;s certificate warning (PMM uses a self-signed certificate)
            </>
          )}
        </div>
      )}
      {error && (
        <div style={{ color: "#F87171", textAlign: "right", marginTop: "2px" }}>
          {error}
        </div>
      )}
    </div>
  );
}
