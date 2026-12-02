// dbplat-observe-context: who owns a database, worked out the same way on every screen.
// The backend decides the owner and sends "context": LIVE for the customer's own
// databases (read only), DEMO for databases RunShore deployed itself.
export const CONTEXTS = {
  LIVE: { text: "CUSTOMER", tag: "[CUSTOMER]", bg: "#12261E", fg: "#56D364", border: "#1F5133", title: "The customer's own database. RunShore only reads it." },
  DEMO: { text: "DEMO", tag: "[DEMO]", bg: "#2D2410", fg: "#E3B341", border: "#5C4813", title: "A database RunShore deployed for the demo." },
  INHOUSE: { text: "INHOUSE", tag: "[INHOUSE]", bg: "#1F2A3A", fg: "#79B8FF", border: "#2E4A66", title: "A RunShore-owned copy restored from a customer dump." },
};

// dbContext reads the backend's context; an older backend without it means a customer database.
export const dbContext = (db) => {
  const c = (db && db.context) || (db && db.owner === "runshore" ? "DEMO" : db && db.owner === "inhouse" ? "INHOUSE" : "LIVE");
  return CONTEXTS[c] ? c : "LIVE";
};

// dbOptionLabel is the text for a database in a drop-down list.
export const dbOptionLabel = (db) => `${CONTEXTS[dbContext(db)].tag} ${db.customer} / ${db.name}`;
