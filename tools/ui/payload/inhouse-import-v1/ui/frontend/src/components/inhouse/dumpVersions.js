// runshore-workspace-remap-v1: engine versions and dump detection for INHOUSE import.

// Supported target versions per engine. Step 3 moves this list to shared config so
// deploy, DEMO and INHOUSE all read the same matrix.
export const ENGINE_VERSIONS = {
  mysql: { label: "MySQL", versions: ["5.7", "8.0", "8.4"], dump: "mysqldump .sql or .sql.gz" },
  postgresql: { label: "PostgreSQL", versions: ["13", "14", "15", "16", "17"], dump: "pg_dump .sql or custom-format .dump" },
  mongodb: { label: "MongoDB", versions: ["6.0", "7.0", "8.0"], dump: "mongodump --archive (.archive or .gz)" },
  sybase: { label: "Sybase ASE", versions: ["16.1"], dump: "dump database file (.dmp)" },
};

// compareVersions("8.0", "5.7") > 0. Missing parts count as 0.
export function compareVersions(a, b) {
  const pa = String(a).split(".").map((n) => parseInt(n, 10) || 0);
  const pb = String(b).split(".").map((n) => parseInt(n, 10) || 0);
  for (let i = 0; i < Math.max(pa.length, pb.length); i += 1) {
    const d = (pa[i] || 0) - (pb[i] || 0);
    if (d) return d;
  }
  return 0;
}

// The supported version that matches a full server version ("8.0.35" -> "8.0", "15.4" -> "15").
export function nearestSupported(engine, full) {
  const list = ENGINE_VERSIONS[engine]?.versions || [];
  return list.find((v) => String(full) === v || String(full).startsWith(`${v}.`)) || "";
}

// detectDump reads the dump header text and returns { engine, version, note }.
export function detectDump(bytes) {
  if (bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) {
    return { engine: "", version: "", note: "Compressed (gzip). Engine and version cannot be read in the browser; choose them below." };
  }
  const head = new TextDecoder("utf-8", { fatal: false }).decode(bytes);
  if (head.startsWith("PGDMP")) {
    return { engine: "postgresql", version: "", note: "PostgreSQL custom-format dump. Choose the source version below." };
  }
  let m = head.match(/MySQL dump [\d.]+\s+Distrib ([\d.]+)/) || head.match(/--\s*Server version\s+([\d.]+)/);
  if (m) return { engine: "mysql", version: m[1], note: `mysqldump header: server ${m[1]}.` };
  m = head.match(/Dumped from database version (\d+(?:\.\d+)?)/);
  if (m) return { engine: "postgresql", version: m[1], note: `pg_dump header: server ${m[1]}.` };
  return { engine: "", version: "", note: "No known dump header found. Choose engine and source version below." };
}
