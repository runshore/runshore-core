// dbplat-observe-context-badge: the CUSTOMER / INHOUSE ownership badge for a database (see dbContext.js).
import { CONTEXTS, dbContext } from "./dbContext";

export default function ContextBadge({ db }) {
  if (!db) return null;
  const c = CONTEXTS[dbContext(db)];
  return (
    <span title={c.title} style={{ display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "11px", fontWeight: 600, whiteSpace: "nowrap", background: c.bg, color: c.fg, border: `1px solid ${c.border}` }}>
      {c.text}
    </span>
  );
}
