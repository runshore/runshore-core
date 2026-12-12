import React, { useState } from "react";
import { PROXY_ORIGIN, onRunShoreHost } from "../services/hosts"; // dbplat-same-host-api, runshore-web-host-v1

function Status({ deployed, status }) {
  const ready = status === "READY" || status === "RUNNING";

  const label =
    status || (deployed ? "RUNNING" : "NOT DEPLOYED");

  return (
    <span
      style={{
        color: ready
          ? "#10B981"
          : deployed
            ? "#F59E0B"
            : "#A4AAB3",
        fontWeight: "normal",
      }}
    >
      ({label})
    </span>
  );
}

function Row({ label, value, command = false, styles }) {
  if (value === undefined || value === null || value === "") {
    return null;
  }

  return (
    <div
      style={
        styles?.connectionInfoRow || {
          display: "flex",
          justifyContent: "space-between",
          gap: "24px",
          padding: "3px 0",
          fontSize: "10px",
        }
      }
    >
      <span style={{ color: "#A4AAB3" }}>{label}</span>

      <span
        style={
          command
            ? {
                color: "#3B82F6",
                textAlign: "right",
                wordBreak: "break-word",
              }
            : {
                textAlign: "right",
                wordBreak: "break-word",
              }
        }
      >
        {value}
      </span>
    </div>
  );
}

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
  const target = onRunShoreHost(url || defaults.url); // runshore-web-host-v1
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
      const destination = onRunShoreHost(data.url || target); // runshore-web-host-v1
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

function CredentialRow({
  label,
  platform,
  credential,
  onShow,
  onHide,
  loading,
}) {
  return (
    <div
      style={{
        display: "flex",
        justifyContent: "space-between",
        gap: "24px",
        padding: "3px 0",
        fontSize: "10px",
      }}
    >
      <span style={{ color: "#A4AAB3" }}>{label}</span>

      <span
        style={{
          display: "flex",
          alignItems: "center",
          gap: "8px",
        }}
      >
        <span
          style={{
            fontFamily: "monospace",
            minWidth: "90px",
            textAlign: "right",
          }}
        >
          {credential ? credential : "••••••••"}
        </span>

        <button
          type="button"
          disabled={loading}
          onClick={() =>
            credential ? onHide() : onShow(platform)
          }
          style={{
            border: "1px solid #A4AAB3",
            background: "transparent",
            color: "#3B82F6",
            borderRadius: "4px",
            padding: "2px 7px",
            cursor: loading ? "wait" : "pointer",
            fontSize: "10px",
          }}
        >
          {loading
            ? "Loading…"
            : credential
              ? "Hide"
              : "Show"}
        </button>
      </span>
    </div>
  );
}

function DatabaseBlock({
  db,
  styles,
  credentials,
  credentialLoading,
  onShowCredential,
  onHideCredential,
}) {
  const platform = String(db.platform || "").toLowerCase();

  return (
    <div style={styles.connectionInfoBlock}>
      <div style={styles.connectionInfoTitle}>
        {String(db.platform || "DATABASE").toUpperCase()}{" "}
        <Status
          deployed={db.deployed}
          status={db.status}
        />
      </div>

      {db.error ? (
        <div
          style={{
            color: "#EF4444",
            fontSize: "10px",
          }}
        >
          [ERROR] {db.error}
        </div>
      ) : !db.deployed ? (
        <div
          style={{
            color: "#A4AAB3",
            fontSize: "10px",
          }}
        >
          Not deployed or not currently running in the selected scope.
        </div>
      ) : (
        <>
          <Row
            label="Scope"
            value={db.scope}
            styles={styles}
          />

          <Row
            label="Namespace"
            value={db.namespace}
            styles={styles}
          />

          <Row
            label="Pod"
            value={db.pod}
            styles={styles}
          />

          <Row
            label="Service"
            value={db.service}
            styles={styles}
          />

          <Row
            label="Username"
            value={db.username}
            styles={styles}
          />

          {db.username && credentials[platform] !== undefined && (
            <CredentialRow
              label="Password"
              platform={platform}
              credential={credentials[platform]}
              loading={credentialLoading[platform]}
              onShow={() => onShowCredential(platform, db.scope)}
              onHide={() => onHideCredential(platform)}
            />
          )}

          <Row
            label="Credential Secret"
            value={db.secretUsed}
            styles={styles}
          />

          {Object.entries(db.env || {}).map(([key, val]) => (
            <Row
              key={`env-${key}`}
              label={key}
              value={val}
              styles={styles}
            />
          ))}

          {Object.entries(db.ports || {}).map(
            ([containerPort, hostAddr]) => (
              <Row
                key={`port-${containerPort}`}
                label={`Port (${containerPort})`}
                value={hostAddr}
                styles={styles}
              />
            )
          )}

          <Row
            label="Shell Access"
            value={db.shellCommand || db.execCommand}
            command
            styles={styles}
          />

          <Row
            label="Port-forward"
            value={db.portForwardCommand}
            command
            styles={styles}
          />

          <Row
            label="Client"
            value={db.clientCommand}
            command
            styles={styles}
          />

          {db.portForwardNote && (
            <div
              style={{
                color: "#F59E0B",
                fontSize: "10px",
                marginTop: "4px",
              }}
            >
              ⚠ {db.portForwardNote}
            </div>
          )}

          {db.note && (
            <div
              style={{
                color: "#F59E0B",
                fontSize: "10px",
                marginTop: "4px",
              }}
            >
              {db.note}
            </div>
          )}
        </>
      )}
    </div>
  );
}

// dbplat-workload-dashboards: one row per dashboard the tool's installer
// recorded (same for Splunk, PMM, New Relic); a note when one cannot exist.
function DashboardRows({ dashboards, styles }) {
  return (dashboards || []).map((d) => (
    <Row
      key={`dash-${d.label}-${d.url || d.note}`}
      label={d.label}
      value={
        d.url ? (
          <a href={onRunShoreHost(d.url)} target="_blank" rel="noreferrer" style={{ color: "#3B82F6" }}>
            {d.title || d.url}
          </a>
        ) : (
          <span style={{ color: "#A4AAB3" }}>{d.note}</span>
        )
      }
      styles={styles}
    />
  ));
}

function ObservabilityBlock({
  name,
  info,
  styles,
  credentials,
  credentialLoading,
  onShowCredential,
  onHideCredential,
}) {
  if (!info) {
    return null;
  }

  const platform = name.toLowerCase().replace(/\s+/g, "");

  return (
    <div style={styles.connectionInfoBlock}>
      <div style={styles.connectionInfoTitle}>
        {name.toUpperCase()}{" "}
        <Status
          deployed={info.deployed}
          status={info.status}
        />
      </div>
        {/* RUNSHORE_SYBASE_WORKLOAD_MONITOR_LINK: internal read-only monitor; independent of New Relic telemetry. */}
        {platform === "newrelic" && (
          <div
            style={{
              display: "flex",
              justifyContent: "space-between",
              alignItems: "center",
              gap: "12px",
              padding: "4px 0",
              fontSize: "10px",
            }}
          >
            <span style={{ color: "#A4AAB3" }}>RunShore Workload Monitor (Sybase)</span>
            <a
              href={`${PROXY_ORIGIN}/workload-monitor?scope=kubernetes&db=sybase`}
              target="_blank"
              rel="noopener noreferrer"
              title="Open RunShore's internal, read-only workload monitor focused on Sybase ASE"
              style={{ color: "#38BDF8", textAlign: "right" }}
            >
              Open
            </a>
          </div>
        )}

      {!info.deployed ? (
        <div
          style={{
            color: "#A4AAB3",
            fontSize: "10px",
          }}
        >
          Not discovered in the current scope.
        </div>
      ) : (
        <>
          <Row
            label="Scope"
            value={info.scope}
            styles={styles}
          />

          <Row
            label="Namespace"
            value={info.namespace}
            styles={styles}
          />

          <Row
            label="Service"
            value={info.service}
            styles={styles}
          />

          <Row
            label="Pod"
            value={info.pod}
            styles={styles}
          />

          {platform === "splunk" && (
            <>
              <Row
                label="Web UI"
                value={info.webUI}
                styles={styles}
              />

              <Row
                label="Web Port"
                value={info.webPort}
                styles={styles}
              />

              <Row
                label="Username"
                value={info.username}
                styles={styles}
              />

              {info.username && (
                <CredentialRow
                  label="Password"
                  platform="splunk"
                  credential={credentials.splunk}
                  loading={credentialLoading.splunk}
                  onShow={() => onShowCredential("splunk", info.scope)}
                  onHide={() => onHideCredential("splunk")}
                />
              )}

              <Row
                label="Credential Secret"
                value={info.secretUsed}
                styles={styles}
              />

              <Row
                label="HEC"
                value={info.hecEndpoint}
                styles={styles}
              />

              <Row
                label="Management API"
                value={info.apiEndpoint}
                styles={styles}
              />

              <Row
                label="Standalone"
                value={info.standaloneResource}
                styles={styles}
              />

              <Row
                label="Standalone Ready"
                value={
                  info.standaloneReady === undefined
                    ? undefined
                    : info.standaloneReady
                      ? "YES"
                      : "NO"
                }
                styles={styles}
              />

              {info.webAccessManaged ? (
                <WebAccessRow
                  url={info.webUI}
                  initialStatus={info.webAccess}
                  tool="splunk"
                />
              ) : (
                <Row
                  label="Web Access"
                  value={info.webAccessManaged === undefined ? undefined : "Manual"}
                  styles={styles}
                />
              )}
            </>
          )}

          {platform !== "splunk" && (
            <>
              <Row
                label="Web UI"
                value={info.webUI}
                styles={styles}
              />

              <Row
                label="Endpoint"
                value={info.endpoint}
                styles={styles}
              />

              <Row
                label="Port"
                value={info.port}
                styles={styles}
              />
            </>
          )}
          
          {platform === "pmm" && (
            <>
              <Row
                label="Local Port"
                value={info.localPort}
                styles={styles}
              />

              <Row
                label="Username"
                value={info.username}
                styles={styles}
              />
          
              {info.username && (
                <CredentialRow
                  label="Password"
                  platform="pmm"
                  credential={credentials.pmm}
                  loading={credentialLoading.pmm}
                  onShow={() => onShowCredential("pmm", info.scope)}
                  onHide={() => onHideCredential("pmm")}
                />
              )}
                    
              <Row
                label="Credential Secret"
                value={info.secretUsed}
                styles={styles}
              />
          
              {info.webAccessManaged ? (
                <WebAccessRow
                  tool="pmm"
                  url={info.webUI}
                  initialStatus={info.webAccess}
                />
              ) : (
                <Row
                  label="Web Access"
                  value="Manual"
                  styles={styles}
                />
              )}
            </>
          )}

          {platform === "newrelic" && (
            <WebAccessRow tool="newrelic" url={info.webUI} />
          )}

          <DashboardRows dashboards={info.dashboards} styles={styles} />

          {Object.entries(info.env || {}).map(([key, val]) => (
            <Row
              key={`env-${key}`}
              label={key}
              value={val}
              styles={styles}
            />
          ))}


          {Object.entries(info.ports || {}).map(
            ([containerPort, hostAddr]) => (
              <Row
                key={`port-${containerPort}`}
                label={`Port (${containerPort})`}
                value={hostAddr}
                styles={styles}
              />
            )
          )}

          <Row
            label="Shell Access"
            value={info.shellCommand || info.execCommand}
            command
            styles={styles}
          />

          <Row
            label="Port-forward"
            value={info.portForwardCommand}
            command
            styles={styles}
          />

          <Row
            label="Client"
            value={info.clientCommand}
            command
            styles={styles}
          />

          {info.portForwardNote && (
            <div
              style={{
                color: "#F59E0B",
                fontSize: "10px",
                marginTop: "4px",
              }}
            >
              ⚠ {info.portForwardNote}
            </div>
          )}

          {info.note && (
            <div
              style={{
                color: "#F59E0B",
                fontSize: "10px",
                marginTop: "4px",
              }}
            >
              {info.note}
            </div>
          )}
        </>
      )}
    </div>
  );
}

export default function ConnectionInfoPanel({
  styles,
  connectionInfoOpen,
  connectionInfoLoading,
  connectionInfoError,
  connectionInfo,
}) {
  const [credentials, setCredentials] = useState({
    splunk: "",
    postgres: "",
    mysql: "",
    mongodb: "",
    sybase: "",
    pmm: "",
  });

  const [credentialLoading, setCredentialLoading] = useState({
    splunk: false,
    postgres: false,
    mysql: false,
    mongodb: false,
    sybase: false,
    pmm: false,
  });

  if (!connectionInfoOpen) {
    return null;
  }

  // FIX: previously hardcoded "/kubernetes/" in the credential URL
  // regardless of which scope the platform was actually deployed under
  // -- confirmed live that Splunk deployed under Docker scope
  // (connectionInfo showed "Scope: docker") could never reveal its
  // password, since this always queried the Kubernetes-scope credential
  // endpoint no matter what. The failure was silent: the fetch likely
  // errored or returned nothing useful, and the only trace was
  // console.error, never surfaced in the UI itself. Now accepts the
  // real, per-block scope (db.scope / info.scope, already displayed
  // correctly elsewhere in this same panel) from the caller instead of
  // assuming one global value.
  async function showCredential(platform, scope) {
    setCredentialLoading((current) => ({
      ...current,
      [platform]: true,
    }));

    try {
      const response = await fetch(
        `/api/v1/connection-info/${platform}/${encodeURIComponent(scope)}/credential`
      );

      if (!response.ok) {
        throw new Error(
          `Credential request failed: HTTP ${response.status}`
        );
      }

      const data = await response.json();

      console.log("[ConnectionInfo] credential response:", {
        platform,
        scope,
        hasCredential: Boolean(data.credential),
      });

      setCredentials((current) => ({
        ...current,
        [platform]: data.credential || "not available (empty)",
      }));
    } catch (error) {
      console.error(
        `Unable to retrieve ${platform} credential (scope: ${scope})`,
        error
      );
      // dbplat-conninfo-passwords: say so on screen instead of doing nothing
      setCredentials((current) => ({
        ...current,
        [platform]: `not available (${String(error.message || error).replace("Credential request failed: ", "")})`,
      }));
    } finally {
      setCredentialLoading((current) => ({
        ...current,
        [platform]: false,
      }));
    }
  }

  function hideCredential(platform) {
    setCredentials((current) => ({
      ...current,
      [platform]: "",
    }));
  }

  const databases = Array.isArray(connectionInfo?.databases)
    ? connectionInfo.databases
    : [];

  const observability = connectionInfo?.observability || {};

  const discoveredObservability = Object.entries(observability).filter(
    ([, info]) => info
  );

  return (
    <section style={styles.connectionInfoPanel}>
      {connectionInfoLoading && (
        <div
          style={{
            color: "#A4AAB3",
            fontSize: "11px",
          }}
        >
          Loading…
        </div>
      )}

      {connectionInfoError && (
        <div
          style={{
            color: "#EF4444",
            fontSize: "11px",
          }}
        >
          [ERROR] {connectionInfoError}
        </div>
      )}

      {connectionInfo && (
        <>
          <Row
            label="Active Scope"
            value={connectionInfo.scope}
            styles={styles}
          />

          {databases.map((db) => (
            <DatabaseBlock
              key={db.platform}
              db={db}
              styles={styles}
              credentials={credentials}
              credentialLoading={credentialLoading}
              onShowCredential={showCredential}
              onHideCredential={hideCredential}
            />
          ))}

          {databases.length === 0 && (
            <div
              style={{
                color: "#A4AAB3",
                fontSize: "10px",
              }}
            >
              No running databases discovered in the current scope.
            </div>
          )}

          {discoveredObservability.length > 0 && (
            <>
              <div
                style={{
                  color: "#F59E0B",
                  fontSize: "11px",
                  fontWeight: "bold",
                  marginTop: "8px",
                  marginBottom: "6px",
                }}
              >
                OBSERVABILITY
              </div>

              {discoveredObservability.map(([platform, info]) => {
                const displayName =
                  platform === "newrelic"
                    ? "New Relic"
                    : platform.charAt(0).toUpperCase() +
                      platform.slice(1);

                return (
                  <ObservabilityBlock
                    key={platform}
                    name={displayName}
                    info={info}
                    styles={styles}
                    credentials={credentials}
                    credentialLoading={credentialLoading}
                    onShowCredential={showCredential}
                    onHideCredential={hideCredential}
                  />
                );
              })}
            </>
          )}
        </>
      )}
    </section>
  );
}
