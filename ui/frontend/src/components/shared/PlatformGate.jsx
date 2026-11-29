// components/shared/PlatformGate.jsx -- runshore-platform-gate-v1
// Shown instead of the workspace (CUSTOMER, INHOUSE or DEMO) until the selected scope's
// platform answers. RunShore's own platform comes first: nothing else can run without it.
const SCOPE_LABEL = { kubernetes: "Kubernetes", aws: "AWS", azure: "Azure", gcp: "GCP" };

export default function PlatformGate({ styles, scope, platform, busy, onDeploy }) {
  const label = SCOPE_LABEL[scope] || String(scope || "").toUpperCase();
  const panel = styles?.panel || {};
  const btn = { height: "32px", padding: "0 14px", borderRadius: "4px", fontSize: "11px", fontWeight: 600, cursor: busy ? "not-allowed" : "pointer", fontFamily: "var(--font-sans)", opacity: busy ? 0.55 : 1 };
  const start = { ...btn, background: "#246B52", border: "1px solid #347D63", color: "#FFFFFF" };
  const neutral = { ...btn, background: "#272C36", border: "1px solid #484F5A", color: "#E3E7EC" };
  const checking = !platform.checked;
  return (
    <section role="status" style={{ ...panel, padding: "18px 20px", display: "flex", flexDirection: "column", gap: "12px", maxWidth: "760px" }}>
      <div style={{ fontSize: "12px", fontWeight: 600, letterSpacing: "0.06em", color: checking ? "#C9CED5" : "#F59E0B" }}>
        {checking ? `CHECKING THE ${label.toUpperCase()} PLATFORM…` : `DEPLOY THE ${label.toUpperCase()} PLATFORM FIRST`}
      </div>
      <div style={{ fontSize: "12px", color: "#C9CED5", lineHeight: 1.6 }}>
        CUSTOMER, INHOUSE and DEMO all run on RunShore&apos;s own platform. Until the {label} platform answers,
        nothing else can run here: no database, registration, restore or report.
      </div>
      {!checking && platform.reason && (
        <div style={{ fontSize: "11px", color: "#A4AAB3", fontFamily: "var(--font-mono, monospace)" }}>
          Status: {platform.reason}{platform.context ? ` (kubectl context ${platform.context})` : ""}
        </div>
      )}
      <div style={{ display: "flex", gap: "10px", alignItems: "center" }}>
        <button type="button" style={start} disabled={busy} onClick={() => {
          if (["aws", "azure", "gcp"].includes(scope) && !window.confirm(`Deploy the ${label} platform?\n\nThis creates billable ${label} cloud resources (a Kubernetes cluster and its network). Destroy removes them again.`)) return;
          onDeploy();
        }}>
          {busy ? "Working…" : `Deploy ${label} platform`}
        </button>
        <button type="button" style={neutral} disabled={busy} onClick={platform.check}>Check again</button>
        <span style={{ fontSize: "11px", color: "#A4AAB3" }}>The same Deploy as in the Platform row above.</span>
      </div>
    </section>
  );
}
