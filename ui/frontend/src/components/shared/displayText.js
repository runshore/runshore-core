// runshore-sentence-case: what the UI shows for the platform's UPPERCASE codes.
// Internal values (POSTGRESQL, NEWRELIC, DEPLOYED, RUNNING ...) are unchanged -- only the text on screen.
// Product names keep their own spelling; everything else is sentence case (one capital, then lowercase),
// with known acronyms kept in capitals.
const NAMES = {
  POSTGRESQL: "PostgreSQL", MYSQL: "MySQL", MONGODB: "MongoDB", SYBASE: "Sybase ASE",
  PMM: "PMM", NEWRELIC: "New Relic", SPLUNK: "Splunk", CLOUDWATCH: "CloudWatch",
  NONE: "None", TRUE: "Yes", FALSE: "No",
};
const ACRONYMS = ["db", "pmm", "aws", "gcp", "ase", "sql", "api", "pitr", "id", "ok"];

export function displayName(value) {
  const raw = String(value ?? "");
  return NAMES[raw.toUpperCase()] || sentenceCase(raw);
}

export function sentenceCase(value) {
  const raw = String(value ?? "").trim();
  if (!raw) return raw;
  const lower = raw.toLowerCase().replace(/\b[a-z]+\b/g, (w) => (ACRONYMS.includes(w) ? w.toUpperCase() : w));
  return lower.charAt(0).toUpperCase() + lower.slice(1);
}
