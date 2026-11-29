// runshore-status-panel: the right-hand status column (same tiles as DEMO's Platform status).
// items: [{ label, value, color? }]
import CollapsibleSection from "./CollapsibleSection";

export default function StatusPanel({ id, styles, title, note, items }) {
  return (
    <CollapsibleSection id={id} style={{ ...(styles?.panel || {}) }} aria-label={title}>
      <div style={{ ...(styles?.panelHeader || {}) }}>
        <h3 style={styles?.panelTitle || {}}>{title}</h3>
        {note && <span style={{ color: "#A4AAB3", fontSize: "11px" }}>{note}</span>}
      </div>
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(135px, 1fr))", gap: "8px", padding: "10px 12px 12px" }}>
        {items.map((item) => (
          <div key={item.label} style={{ minWidth: 0, display: "flex", flexDirection: "column", gap: "4px", padding: "9px 10px", border: "1px solid #313742", borderRadius: "6px", background: "#202630" }}>
            <span style={{ color: "#A4AAB3", fontSize: "10px", letterSpacing: "0.06em", textTransform: "uppercase" }}>{item.label}</span>
            <strong style={{ color: item.color || "#E5E7EB", fontSize: "12px", overflowWrap: "anywhere" }}>{item.value}</strong>
          </div>
        ))}
      </div>
    </CollapsibleSection>
  );
}
