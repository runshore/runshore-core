import { useState, useEffect, useCallback } from "react";
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

// Key fields are masked with CSS instead of a password box where the browser
// supports it, so Chrome does not offer to save API keys as passwords.
const MASK_WITHOUT_PASSWORD =
  typeof CSS !== "undefined" &&
  typeof CSS.supports === "function" &&
  CSS.supports("-webkit-text-security", "disc");

// Per-field status after a save attempt: "idle" | "saving" | "saved" | "error"
function FieldStatus({ state, reason }) {
  if (state === "saving") {
    return <span style={{ color: "#A4AAB3", fontSize: "10px" }}>saving…</span>;
  }
  if (state === "saved") {
    return <span style={{ color: "#10B981", fontSize: "10px" }}>saved</span>;
  }
  if (state === "error") {
    return (
      <span style={{ color: "#EF4444", fontSize: "10px" }} title={reason}>
        failed{reason ? `: ${reason}` : ""}
      </span>
    );
  }
  return null;
}

// runshore-setup-checklist-v1: what still needs supplying, at the top of ADMIN. Status only --
// the backend never sends a value, only whether it is there and where it is kept.
const CHECK_ICON = { ok: "✓", missing: "✗", warn: "!" };
const CHECK_COLOUR = { ok: "#10B981", missing: "#EF4444", warn: "#E0B26A" };

function SetupChecklist({ styles, refreshKey }) {
  const [items, setItems] = useState(null);
  useEffect(() => {
    let cancelled = false;
    fetch(`${BACKEND_ORIGIN}/api/v1/admin/setup-checklist`)
      .then((r) => r.json())
      .then((d) => { if (!cancelled) setItems(d.items || []); })
      .catch(() => { if (!cancelled) setItems([]); });
    return () => { cancelled = true; };
  }, [refreshKey]);
  if (!items || items.length === 0) return null;
  const open = items.filter((i) => i.status !== "ok").length;
  return (
    <div style={styles.connectionInfoBlock}>
      <div style={styles.connectionInfoTitle}>
        SETUP CHECKLIST {open ? `(${open} to look at)` : "(all done)"}
      </div>
      {items.map((it) => (
        <div key={it.id} style={{ display: "flex", gap: "8px", fontSize: "11px", lineHeight: 1.45, padding: "2px 0" }}>
          <span style={{ color: CHECK_COLOUR[it.status] || "#A4AAB3", flex: "0 0 12px", fontWeight: 700 }}>
            {CHECK_ICON[it.status] || "?"}
          </span>
          <span style={{ color: "#E3E7EC", flex: "0 0 190px" }}>
            {it.field ? (
              <a href={`#admin-field-${it.field}`} style={{ color: "#E3E7EC" }}>{it.label}</a>
            ) : it.label}
          </span>
          <span style={{ color: "#A4AAB3" }}>{it.detail}</span>
        </div>
      ))}
    </div>
  );
}

function CredentialField({ styles, cred, onSave }) {
  const [value, setValue] = useState("");
  const [status, setStatus] = useState("idle");
  const [reason, setReason] = useState("");

  const handleSave = async () => {
    if (!value.trim()) {
      return;
    }
    setStatus("saving");
    const result = await onSave(cred.key, value);
    if (result.success) {
      setStatus("saved");
      setValue("");
    } else {
      setStatus("error");
      setReason(result.reason || result.error || "unknown error");
    }
  };

  return (
    <div
      id={`admin-field-${cred.key}`}
      style={{
        borderBottom: "1px dashed #313742",
        paddingBottom: "10px",
        marginBottom: "10px",
      }}
    >
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "baseline",
          marginBottom: "4px",
        }}
      >
        <span
          style={{
            fontSize: "10px",
            fontWeight: "bold",
            color: "#F9FAFB",
          }}
        >
          {cred.label}
        </span>
        <span
          style={{
            fontSize: "10px",
            color: cred.configured ? "#10B981" : "#A4AAB3",
          }}
        >
          {cred.configured ? "configured" : "not set"}
        </span>
      </div>

      <div style={{ fontSize: "10px", color: "#A4AAB3", marginBottom: "6px" }}>
        {cred.description}
      </div>

      {cred.help && (
        <div
          style={{
            fontSize: "10px",
            color: "#767E89",
            fontStyle: "italic",
            marginBottom: "6px",
          }}
        >
          Where to find it: {cred.help}
        </div>
      )}

      <div style={{ display: "flex", gap: "6px" }}>
        <input
          type={
            cred.secret === false || MASK_WITHOUT_PASSWORD ? "text" : "password"
          }
          name={`dbplat-${cred.key.toLowerCase()}`}
          autoComplete={
            cred.secret !== false && !MASK_WITHOUT_PASSWORD
              ? "new-password"
              : "off"
          }
          autoCorrect="off"
          autoCapitalize="off"
          spellCheck={false}
          data-lpignore="true"
          data-1p-ignore="true"
          data-form-type="other"
          value={value}
          onChange={(e) => setValue(e.target.value)}
          placeholder={
            cred.configured && cred.value ? cred.value : "enter value"
          }
          style={{
            ...styles.formSelect,
            flex: 1,
            cursor: "text",
            ...(cred.secret !== false && MASK_WITHOUT_PASSWORD
              ? { WebkitTextSecurity: "disc" }
              : {}),
          }}
        />
        <button
          type="button"
          onClick={handleSave}
          disabled={status === "saving" || !value.trim()}
          style={{
            ...styles.btnPrimary,
            width: "auto",
            padding: "6px 14px",
            fontSize: "10px",
            marginTop: 0,
            opacity: status === "saving" || !value.trim() ? 0.5 : 1,
            cursor:
              status === "saving" || !value.trim() ? "default" : "pointer",
          }}
        >
          Save
        </button>
      </div>

      <div style={{ marginTop: "4px" }}>
        <FieldStatus state={status} reason={reason} />
      </div>
    </div>
  );
}

function LicenseFileStatus({ licenseFile }) {
  if (!licenseFile) {
    return null;
  }
  const uploaded = Boolean(licenseFile.uploaded);
  return (
    <div style={{ marginBottom: "8px" }}>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "baseline",
          fontSize: "10px",
        }}
      >
        <span style={{ fontWeight: "bold", color: "#F9FAFB" }}>
          Licence file
        </span>
        <span
          style={{ fontSize: "10px", color: uploaded ? "#10B981" : "#A4AAB3" }}
        >
          {uploaded
            ? `uploaded${licenseFile.uploaded_at ? " " + licenseFile.uploaded_at : ""}`
            : "not uploaded"}
        </span>
      </div>
      <div style={{ fontSize: "10px", color: "#A4AAB3", marginTop: "2px" }}>
        {uploaded
          ? "Used the next time Splunk is deployed."
          : "Splunk runs its 60-day trial, then can switch to the free licence (500 MB a day). Upload a licence file only if you have one."}
      </div>
    </div>
  );
}

function SplunkLicenseSection({ styles, help, licenseFile, onUploaded }) {
  const [status, setStatus] = useState(null);
  const loading = status === null; // the status is requested once, when this section first shows
  const [uploadState, setUploadState] = useState("idle");
  const [uploadError, setUploadError] = useState("");

  useEffect(() => {
    let gone = false;
    fetch(`${BACKEND_ORIGIN}/api/v1/admin/credentials/splunk-license-status`)
      .then((response) => response.json())
      .then((data) => { if (!gone) setStatus(data); })
      .catch((error) => { if (!gone) setStatus({ available: false, reason: String(error) }); });
    return () => { gone = true; };
  }, []);

  const handleUpload = async (event) => {
    const file = event.target.files?.[0];
    if (!file) {
      return;
    }

    setUploadState("uploading");

    const formData = new FormData();
    formData.append("file", file);

    try {
      const response = await fetch(
        `${BACKEND_ORIGIN}/api/v1/admin/credentials/splunk-license`,
        { method: "POST", body: formData }
      );
      const data = await response.json();
      if (data.success) {
        setUploadState("uploaded");
        setUploadError("");
        if (onUploaded) {
          onUploaded();
        }
      } else {
        setUploadState("error");
        setUploadError(data.error || data.reason || "");
      }
    } catch (error) {
      setUploadState("error");
      setUploadError(String(error));
    }

    event.target.value = "";
  };

  return (
    <div>
      <div
        style={{
          fontSize: "11px",
          fontWeight: "bold",
          color: "#F59E0B",
          marginBottom: "8px",
          letterSpacing: "0.05em",
        }}
      >
        SPLUNK LICENSE
      </div>

      {help && (
        <div
          style={{
            fontSize: "10px",
            color: "#767E89",
            fontStyle: "italic",
            marginBottom: "8px",
          }}
        >
          Where to find it: {help}
        </div>
      )}

      <LicenseFileStatus licenseFile={licenseFile} />

      {loading && (
        <div style={{ fontSize: "10px", color: "#A4AAB3" }}>
          Running Splunk: checking…
        </div>
      )}

      {!loading && status && !status.available && (
        <div style={{ fontSize: "10px", color: "#A4AAB3", marginBottom: "8px" }}>
          Running Splunk: {status.reason}
        </div>
      )}

      {!loading && status && status.available && (
        <div style={{ marginBottom: "10px" }}>
          <div style={{ fontSize: "10px", color: "#A4AAB3" }}>
            Running Splunk:
          </div>
          {status.licenses.map((lic, i) => (
            <div
              key={i}
              style={{
                fontSize: "10px",
                display: "flex",
                justifyContent: "space-between",
                padding: "2px 0",
              }}
            >
              <span
                style={{
                  color: lic.is_trial_license ? "#F59E0B" : "#10B981",
                }}
              >
                {lic.label}
              </span>
              <span style={{ color: "#A4AAB3" }}>
                {lic.days_remaining != null
                  ? `${lic.days_remaining}d left`
                  : "—"}
              </span>
            </div>
          ))}
        </div>
      )}

      <label
        style={{
          ...styles.btnPrimary,
          width: "auto",
          display: "inline-block",
          padding: "6px 14px",
          fontSize: "10px",
          marginTop: 0,
          cursor: "pointer",
        }}
      >
        {uploadState === "uploading" ? "Uploading…" : "Upload .lic file"}
        <input
          type="file"
          accept=".lic"
          onChange={handleUpload}
          style={{ display: "none" }}
        />
      </label>

      {uploadState === "uploaded" && (
        <span style={{ color: "#10B981", fontSize: "10px", marginLeft: "8px" }}>
          Saved — used on next Splunk deploy
        </span>
      )}
      {uploadState === "error" && (
        <span style={{ color: "#EF4444", fontSize: "10px", marginLeft: "8px" }}>
          Upload failed{uploadError ? `: ${uploadError}` : ""}
        </span>
      )}
    </div>
  );
}

export default function AdminCredentialsPanel({
  styles,
  adminCredentialsOpen,
  domainScope,
  selectedDB,
}) {
  const [credentials, setCredentials] = useState([]);
  const [splunkHelp, setSplunkHelp] = useState("");
  const [licenseFile, setLicenseFile] = useState(null);
  const [loadedKey, setLoadedKey] = useState(null);
  const [reloadTick, setReloadTick] = useState(0);
  const reload = useCallback(() => setReloadTick((n) => n + 1), []);
  const requestKey = `${domainScope || ""}|${selectedDB || ""}`;
  // "Loading…" is derived: what is on screen was loaded for a different scope or database than the selected one.
  const loading = adminCredentialsOpen && loadedKey !== requestKey;

  useEffect(() => {
    if (!adminCredentialsOpen) return undefined;
    let gone = false;
    const params = new URLSearchParams();
    if (domainScope) params.set("scope", domainScope);
    if (selectedDB && selectedDB !== "NONE") {
      params.set("database", selectedDB.toLowerCase());
    }
    fetch(`${BACKEND_ORIGIN}/api/v1/admin/credentials?${params.toString()}`)
      .then((response) => response.json())
      .then((data) => {
        if (gone) return;
        setCredentials(data.credentials || []);
        setSplunkHelp(data.splunk_license_help || "");
        setLicenseFile(data.splunk_license_file || null);
        setLoadedKey(requestKey);
      })
      .catch(() => {
        if (gone) return;
        setCredentials([]);
        setLoadedKey(requestKey);
      });
    return () => { gone = true; };
  }, [adminCredentialsOpen, domainScope, selectedDB, requestKey, reloadTick]);

  const handleSaveField = async (key, value) => {
    try {
      const response = await fetch(
        `${BACKEND_ORIGIN}/api/v1/admin/credentials`,
        {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ key, value }),
        }
      );
      const data = await response.json();
      if (data.success) {
        reload();
      }
      return data;
    } catch (error) {
      return { success: false, error: String(error) };
    }
  };

  if (!adminCredentialsOpen) {
    return null;
  }

  return (
    <div style={styles.connectionInfoPanel}>
      <SetupChecklist styles={styles} refreshKey={credentials} />
      <div style={styles.connectionInfoBlock}>
        <div style={styles.connectionInfoTitle}>
          ADMIN — CREDENTIALS ({domainScope || "all scopes"})
        </div>

        {loading && (
          <div style={{ fontSize: "10px", color: "#A4AAB3" }}>Loading…</div>
        )}

        {!loading && credentials.length === 0 && (
          <div style={{ fontSize: "10px", color: "#A4AAB3" }}>
            No credentials relevant to this scope.
          </div>
        )}

        {!loading &&
          credentials.map((cred) => (
            <CredentialField
              key={cred.key}
              styles={styles}
              cred={cred}
              onSave={handleSaveField}
            />
          ))}
      </div>

      <SplunkLicenseSection
        styles={styles}
        help={splunkHelp}
        licenseFile={licenseFile}
        onUploaded={reload}
      />
    </div>
  );
}
