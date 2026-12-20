#!/usr/bin/env bash
# =============================================================================
# runshore-v2-step1-workspace-remap-v1.sh
# RUN ON: Mac (any Terminal). Frontend-only change to ~/runshore-v2.
#
# What it does
#   CUSTOMER  unchanged (customer connection details, read only).
#   INHOUSE   new "Customer dump import" screen (detects dump engine/version,
#             choose target version, upgrade/downgrade check). Restore button
#             stays disabled until the backend endpoint exists (step 4).
#   DEMO      the V1 all-actions screen (deploy, workload, failover / PITR,
#             assess, monitor) with yesterday's look. URL ?mode=demo.
#   Guided tour stays available at ?mode=learn (no workspace button).
#
# Safety
#   - Checks every source anchor first; stops before writing if any is missing.
#   - Backs up every file it changes to logs/backups/workspace-remap-<time>/.
#   - Runs the Vite production build; restores the backup if it fails.
#   - Idempotent: a second run detects the change and only re-runs the build.
#   - No backend changes, no service restarts, no git commit/push, Docker untouched.
#   - Output is logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
FE="$REPO/ui/frontend"
SRC="$FE/src"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/workspace-remap-$TS"
LOGDIR="$REPO/logs/ui-changes"
LOG="$LOGDIR/workspace-remap-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-step1.XXXXXX")"
NEWFILE="$SRC/components/inhouse/InhouseImportPanel.jsx"
CHANGED=(App.jsx components/observe/observeMode.js components/observe/ObserveWorkspace.jsx components/observe/dbContext.js components/observe/CustomerDatabasesPanel.jsx)
APPLIED=0

mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1

finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then
    echo; echo "=== FAILED (exit $rc): restoring backup ==="
    restore_backup || true
  fi
  rm -rf "$WORK"
  echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT

run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }

restore_backup() {
  for f in "${CHANGED[@]}"; do
    if [ -f "$BACKUP/src/$f" ]; then run cp -p "$BACKUP/src/$f" "$SRC/$f"; fi
  done
  if [ -f "$BACKUP/NEWFILE_CREATED" ]; then
    run rm -f "$NEWFILE"
    rmdir "$SRC/components/inhouse" 2>/dev/null || true
  fi
  echo "Backup restored. Files are as they were before this script."
}

sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }

# ---- embedded files (written to a temp folder, then copied into the repo) ---
write_embedded() {
  cat > "$WORK/patch.py" <<'RS_EOF_PATCH'
#!/usr/bin/env python3
# runshore-workspace-remap-v1 patcher. Usage: patch.py check|apply <frontend/src>
# check: every anchor must occur exactly once (or the replacement already present -> "done").
# apply: replace in memory, write only when every file is consistent.
import sys, pathlib

mode, src = sys.argv[1], pathlib.Path(sys.argv[2])

PATCHES = {
    "App.jsx": [
        ('import DemoExperience from "./components/observe/DemoExperience";\n',
         'import DemoExperience from "./components/observe/DemoExperience";\n'
         'import InhouseImportPanel from "./components/inhouse/InhouseImportPanel"; // runshore-workspace-remap-v1\n'),
        ('const next = mode === "learn" ? "connect"',
         'const next = mode === "learn" || mode === "inhouse" ? "connect"'),
        ('aria-label="Customer or Inhouse workspace"',
         'aria-label="Workspace"'),
        ("{ id: 'build', label: 'INHOUSE', desc: 'RunShore-owned platform environments. Select a deployment platform and manage platform databases.', accent: '#1F2A3A', border: '#2E4A66', fg: '#79B8FF' },",
         "{ id: 'inhouse', label: 'INHOUSE', desc: 'Restore a customer-supplied database dump into a RunShore database. Choose the target version; a newer target upgrades.', accent: '#1F2A3A', border: '#2E4A66', fg: '#79B8FF' },"),
        ("{ id: 'learn', label: 'DEMO', desc: 'Guided product familiarisation using sample data. No customer connections or infrastructure operations.', accent: '#2D2410', border: '#5C4813', fg: '#E3B341' }].map((m) => {",
         "{ id: 'build', label: 'DEMO', desc: 'Every RunShore action, as in V1, on RunShore-deployed databases: deploy, workload, failover / PITR, assess, monitor.', accent: '#2D2410', border: '#5C4813', fg: '#E3B341' }].map((m) => {"),
        ("<DemoExperience />\n      ) : (",
         "<DemoExperience />\n      ) : appMode === 'inhouse' ? (\n        <InhouseImportPanel styles={styles} />\n      ) : ("),
    ],
    "components/observe/ObserveWorkspace.jsx": [
        ('{live ? "CUSTOMER" : "INHOUSE"}', '{live ? "CUSTOMER" : "DEMO"}'),
        ('>INHOUSE only</span>', '>DEMO only</span>'),
        ('>Open in INHOUSE</button>', '>Open in DEMO</button>'),
        ('demo: "Inhouse observability across platform databases"', 'demo: "Observability across RunShore demo databases"'),
        ('"RunShore-owned environments. Platform deployment and lifecycle actions are available here."',
         '"RunShore demo environments. Every action is available here: deploy, workload, failover / PITR, assess, monitor."'),
    ],
    "components/observe/dbContext.js": [
        ('DEMO: { text: "INHOUSE", tag: "[INHOUSE]",', 'DEMO: { text: "DEMO", tag: "[DEMO]",'),
    ],
    "components/observe/CustomerDatabasesPanel.jsx": [
        ('"No inhouse databases yet. Deploy an environment from the platform workspace."',
         '"No demo databases yet. Deploy one with the Platform buttons above."'),
    ],
}

bad = 0
out = {}
for rel, pairs in PATCHES.items():
    path = src / rel
    text = path.read_text(encoding="utf-8")
    for old, new in pairs:
        n_old, n_new = text.count(old), text.count(new)
        short = old.replace("\n", "\\n")[:70]
        if n_old == 1:
            state = "ok"
            text = text.replace(old, new)
        elif n_old == 0 and n_new == 1:
            state = "already applied"
        else:
            state = f"PROBLEM (anchor found {n_old}x, replacement found {n_new}x)"
            bad += 1
        print(f"  {rel}: [{state}] {short}")
    out[path] = text

if bad:
    print(f"STOP: {bad} anchor(s) missing or ambiguous. Nothing was written.")
    sys.exit(2)
if mode == "apply":
    for path, text in out.items():
        path.write_text(text, encoding="utf-8")
        print(f"  written: {path}")
print("anchors: all good")
RS_EOF_PATCH
  cat > "$WORK/observeMode.js" <<'RS_EOF_MODE'
// dbplat-observe-mode: RunShore has three workspaces, shown with one layout where they share views.
// runshore-workspace-remap-v1:
//   CUSTOMER (internal id observe) -- the customer's own databases. Connection details only. Read only. Green.
//   INHOUSE  (internal id inhouse) -- customer-supplied dumps restored into RunShore databases. Blue.
//   DEMO     (internal id build)   -- every RunShore action (as in V1) on RunShore-deployed databases. Amber.
//   learn                          -- the guided tour (sample data), reached with ?mode=learn.
// CUSTOMER and DEMO use the same views; Workload and Failover / PITR are DEMO only (shown locked in
// CUSTOMER so the menu keeps its shape).
// The workspace and the view live in the URL so refresh, bookmarks and links keep them:
//   ?mode=customer&view=connect, ?mode=inhouse, ?mode=demo&view=assess, no mode = DEMO Databases.
// An old link with view=environment opens DEMO Databases.

export const APP_MODES = ["build", "observe", "inhouse", "learn"];
export const SHARED_VIEWS = ["connect", "discover", "activity", "assess", "monitor"];
export const DEMO_ONLY_VIEWS = ["workload", "failover"];
export const OBSERVE_VIEWS = [...SHARED_VIEWS, ...DEMO_ONLY_VIEWS];

export const isLive = (mode) => mode === "observe";
export const defaultView = () => "connect";

function params() {
  try {
    return new URLSearchParams(window.location.search);
  } catch {
    return new URLSearchParams();
  }
}

export function readAppMode() {
  const mode = (params().get("mode") || "").toLowerCase();
  if (mode === "observe" || mode === "live" || mode === "customer") return "observe";
  if (mode === "inhouse") return "inhouse";
  if (mode === "learn") return "learn";
  return "build"; // ?mode=demo, legacy links and no mode open DEMO (all V1 actions).
}

export function readObserveView(mode = readAppMode()) {
  let view = (params().get("view") || "").toLowerCase();
  if (view === "collector") view = "monitor"; // Collector is part of Monitor now (old links)
  return OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
}

// writeUrl updates the address bar without a reload.
export function writeUrl(mode, view) {
  try {
    const p = params();
    const v = OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
    if (isLive(mode)) {
      p.set("mode", "customer");
      p.set("view", v);
    } else if (mode === "learn") {
      p.set("mode", "learn");
      p.set("view", v);
    } else if (mode === "inhouse") {
      p.set("mode", "inhouse");
      p.delete("view");
    } else {
      p.set("mode", "demo");
      p.set("view", v);
    }
    const query = p.toString();
    const url = `${window.location.pathname}${query ? `?${query}` : ""}${window.location.hash}`;
    window.history.pushState({ mode, view: v }, "", url);
  } catch {
    // The address bar is a convenience; the workspace still switches in memory.
  }
}
RS_EOF_MODE
  cat > "$WORK/InhouseImportPanel.jsx" <<'RS_EOF_PANEL'
// runshore-workspace-remap-v1: INHOUSE > Customer dump import.
// INHOUSE takes a database dump supplied by the customer and restores it into a
// RunShore-owned database. The customer's version may differ from what RunShore runs,
// so the operator chooses the target engine version; a newer target means the restore
// also upgrades. Downgrades are refused.
//
// This screen reads only the first 64 KB of the chosen file, in the browser, to detect
// the engine and source version. Nothing is uploaded until the INHOUSE restore endpoint
// exists (planned step 4); until then Restore is disabled and says why.
import { useMemo, useState } from "react";

// Supported target versions per engine. Step 3 moves this list to shared config so
// deploy, DEMO and INHOUSE all read the same matrix.
export const ENGINE_VERSIONS = {
  mysql: { label: "MySQL", versions: ["5.7", "8.0", "8.4"], dump: "mysqldump .sql or .sql.gz" },
  postgresql: { label: "PostgreSQL", versions: ["13", "14", "15", "16", "17"], dump: "pg_dump .sql or custom-format .dump" },
  mongodb: { label: "MongoDB", versions: ["6.0", "7.0", "8.0"], dump: "mongodump --archive (.archive or .gz)" },
  sybase: { label: "Sybase ASE", versions: ["16.0"], dump: "dump database file (.dmp)" },
};

const STEPS = [
  { id: "upload", label: "Dump file", desc: "Choose the customer's dump" },
  { id: "version", label: "Versions", desc: "Source detected, target chosen" },
  { id: "restore", label: "Restore", desc: "Into a RunShore database" },
  { id: "upgrade", label: "Upgrade check", desc: "When target is newer" },
];

const ACCENT = { bg: "#1F2A3A", border: "#2E4A66", fg: "#79B8FF" };
const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#1F6FEB", borderColor: "#2F81F7", color: "#FFFFFF" };
const field = { height: "30px", padding: "0 8px", borderRadius: "4px", border: "1px solid #484F5A", background: "#1B1F27", color: "#E3E7EC", fontSize: "12px", fontFamily: "var(--font-sans)" };
const label = { display: "block", color: "#A4AAB3", fontSize: "12px", marginBottom: "4px", letterSpacing: "0.04em" };

function pill(tone) {
  const t = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  }[tone] || { background: "#22252F", color: "#A4AAB3", border: "#313742" };
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "12px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
}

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
function nearestSupported(engine, full) {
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

export default function InhouseImportPanel({ styles }) {
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  const [file, setFile] = useState(null);
  const [detected, setDetected] = useState(null);
  const [engine, setEngine] = useState("mysql");
  const [source, setSource] = useState("");
  const [target, setTarget] = useState("");
  const [name, setName] = useState("");

  const versions = ENGINE_VERSIONS[engine]?.versions || [];

  const onFile = async (event) => {
    const f = event.target.files && event.target.files[0];
    setFile(f || null);
    setDetected(null);
    if (!f) return;
    const bytes = new Uint8Array(await f.slice(0, 65536).arrayBuffer());
    const d = detectDump(bytes);
    setDetected(d);
    if (d.engine) setEngine(d.engine);
    const eng = d.engine || engine;
    const src = d.version ? nearestSupported(eng, d.version) : "";
    setSource(src);
    setTarget(src || "");
    if (!name) setName(f.name.replace(/\.(sql|dump|archive|dmp|gz)+$/gi, "").replace(/[^a-z0-9-]+/gi, "-").toLowerCase().slice(0, 40));
  };

  const plan = useMemo(() => {
    if (!source || !target) return { tone: "info", text: "Choose the source and target versions." };
    const c = compareVersions(target, source);
    if (c < 0) return { tone: "bad", text: `Downgrade ${source} → ${target} is not supported. Choose ${source} or newer.` };
    if (c > 0) return { tone: "warn", text: `Upgrade ${source} → ${target}. RunShore restores into ${ENGINE_VERSIONS[engine].label} ${target} and runs the engine's upgrade checks.` };
    return { tone: "ok", text: `Same version (${target}). Straight restore, no upgrade.` };
  }, [engine, source, target]);

  const stepState = {
    upload: file ? "done" : "todo",
    version: file && source && target && plan.tone !== "bad" ? "done" : "todo",
    restore: "pending",
    upgrade: plan.tone === "warn" ? "pending" : "skip",
  };

  return (
    <div style={{ display: "flex", gap: "24px", alignItems: "stretch", width: "100%", padding: "0 11px", boxSizing: "border-box", minWidth: 0 }}>
      <nav aria-label="INHOUSE menu" style={{ flex: "0 0 220px", width: "220px", minWidth: "190px", maxWidth: "240px", display: "flex", flexDirection: "column", gap: "6px" }}>
        <div style={{ fontSize: "12px", letterSpacing: "0.08em", textTransform: "uppercase", color: ACCENT.fg, padding: "0 4px 4px" }}>INHOUSE · Dump import</div>
        {STEPS.map((s, i) => {
          const st = stepState[s.id];
          return (
            <div key={s.id} style={{ padding: "9px 12px", borderRadius: "6px", border: `1px solid ${st === "done" ? ACCENT.border : "#313742"}`, background: st === "done" ? ACCENT.bg : "#22252F", fontSize: "12px" }}>
              <div style={{ fontWeight: 600, textTransform: "uppercase", letterSpacing: "0.06em", color: st === "done" ? ACCENT.fg : "#E3E7EC" }}>
                {i + 1} · {s.label} {st === "done" ? "✓" : ""}
              </div>
              <div style={{ color: "#A4AAB3", marginTop: "2px" }}>{st === "skip" ? "Not needed" : s.desc}</div>
            </div>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
          Customer-supplied dumps are restored into RunShore-owned databases. The customer's own database is never touched.
        </div>
      </nav>

      <div style={{ flex: "1 1 0", minWidth: 0, display: "flex", flexDirection: "column", gap: "16px" }}>
        <section style={panel}>
          <div style={header}>
            <h3 style={title}>Customer dump import</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>The file is read locally to detect its version. Nothing is uploaded yet.</span>
          </div>
          <div style={{ padding: "14px 12px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))", gap: "14px", alignItems: "end" }}>
            <div style={{ gridColumn: "1 / -1" }}>
              <span style={label}>1 · DUMP FILE</span>
              <input type="file" onChange={onFile} style={{ ...field, height: "auto", padding: "6px 8px", width: "100%", boxSizing: "border-box" }} />
              {file && (
                <div style={{ marginTop: "6px", color: "#C9CED5", fontSize: "12px" }}>
                  {file.name} · {(file.size / 1048576).toFixed(1)} MB{detected ? ` · ${detected.note}` : ""}
                </div>
              )}
            </div>
            <label>
              <span style={label}>ENGINE</span>
              <select style={{ ...field, width: "100%" }} value={engine} onChange={(e) => { setEngine(e.target.value); setSource(""); setTarget(""); }}>
                {Object.entries(ENGINE_VERSIONS).map(([id, e]) => <option key={id} value={id}>{e.label}</option>)}
              </select>
            </label>
            <label>
              <span style={label}>2 · SOURCE VERSION (customer)</span>
              <select style={{ ...field, width: "100%" }} value={source} onChange={(e) => { setSource(e.target.value); if (!target) setTarget(e.target.value); }}>
                <option value="">Choose…</option>
                {versions.map((v) => <option key={v} value={v}>{v}</option>)}
              </select>
            </label>
            <label>
              <span style={label}>TARGET VERSION (RunShore)</span>
              <select style={{ ...field, width: "100%" }} value={target} onChange={(e) => setTarget(e.target.value)}>
                <option value="">Choose…</option>
                {versions.map((v) => <option key={v} value={v}>{v}</option>)}
              </select>
            </label>
            <label>
              <span style={label}>RUNSHORE DATABASE NAME</span>
              <input style={{ ...field, width: "100%", boxSizing: "border-box" }} value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. acme-mysql-import" />
            </label>
            <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap" }}>
              <span style={pill(plan.tone)}>{plan.text}</span>
            </div>
            <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px" }}>
              <button type="button" style={{ ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled title="Needs the INHOUSE restore endpoint (planned step 4).">
                3 · Restore into RunShore
              </button>
              <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Accepted formats: {ENGINE_VERSIONS[engine].dump}. Restore arrives with the backend update (step 4).</span>
            </div>
          </div>
        </section>

        <section style={panel}>
          <div style={header}>
            <h3 style={title}>Imported databases</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Restored customer dumps, with source and target version</span>
          </div>
          <div style={{ padding: "14px 12px", color: "#A4AAB3", fontSize: "12px" }}>
            No imported databases yet.
          </div>
        </section>
      </div>
    </div>
  );
}
RS_EOF_PANEL
}

step "1. Preflight (read only)"
echo "Repo: $REPO"
[ -d "$SRC" ] || { echo "STOP: $SRC not found."; exit 1; }
run git -C "$REPO" branch --show-current || true
run git -C "$REPO" log -1 --oneline || true
echo "+ git status --short (your uncommitted work is preserved)"
git -C "$REPO" status --short || true
for f in "${CHANGED[@]}"; do [ -f "$SRC/$f" ] || { echo "STOP: missing $SRC/$f"; exit 1; }; done
run node -v
run npm -v
write_embedded

step "2. Idempotency check"
if grep -q "runshore-workspace-remap-v1" "$SRC/components/observe/observeMode.js" \
   && [ -f "$NEWFILE" ] && grep -q "InhouseImportPanel" "$SRC/App.jsx"; then
  echo "Already applied. Re-running the build only."
  ( cd "$FE" && run npm run build )
  echo; echo "RESULT: already applied, build OK."
  exit 0
fi
echo "Not applied yet."

step "3. Check every source anchor (nothing is written)"
run python3 "$WORK/patch.py" check "$SRC"

echo
read -r -p "Apply step 1 (workspace remap)? (Type y and Enter. Do not paste other commands while this waits.) " ans
[ "$ans" = "y" ] || { echo "Cancelled. Nothing changed."; exit 0; }

step "4. Backup"
run mkdir -p "$BACKUP/src"
for f in "${CHANGED[@]}"; do
  run mkdir -p "$BACKUP/src/$(dirname "$f")"
  run cp -p "$SRC/$f" "$BACKUP/src/$f"
done
{
  echo "Created: $(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "Script: runshore-v2-step1-workspace-remap-v1.sh"
  echo "HEAD: $(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo n/a)"
  echo; echo "Git status at backup time:"; git -C "$REPO" status --short 2>/dev/null || true
  echo; echo "SHA-256:"; (cd "$BACKUP" && sha src/*.jsx src/components/observe/*)
} > "$BACKUP/MANIFEST.txt"
echo "Backup: $BACKUP"

step "5. Apply"
APPLIED=1
run python3 "$WORK/patch.py" apply "$SRC"
run cp "$WORK/observeMode.js" "$SRC/components/observe/observeMode.js"
if [ ! -f "$NEWFILE" ]; then touch "$BACKUP/NEWFILE_CREATED"; fi
run mkdir -p "$SRC/components/inhouse"
run cp "$WORK/InhouseImportPanel.jsx" "$NEWFILE"

step "6. Validate"
( cd "$REPO" && run git diff --check -- "ui/frontend/src" ) || { echo "Whitespace check failed."; exit 1; }
( cd "$FE" && run npm run build )
APPLIED=0

step "7. Done"
echo "Changed: ${CHANGED[*]}"
echo "Added:   src/components/inhouse/InhouseImportPanel.jsx"
echo
echo "Check in the browser (Vite reloads by itself, no restart needed):"
echo "  http://127.0.0.1:5173/?mode=customer&view=connect   CUSTOMER"
echo "  http://127.0.0.1:5173/?mode=inhouse                 INHOUSE dump import"
echo "  http://127.0.0.1:5173/?mode=demo&view=connect       DEMO (all V1 actions)"
echo "  http://127.0.0.1:5173/?mode=learn                   guided tour (kept)"
echo
echo "Rollback:"
echo "  for f in ${CHANGED[*]}; do cp -p \"$BACKUP/src/\$f\" \"$SRC/\$f\"; done; rm -f \"$NEWFILE\""
echo
echo "RESULT: step 1 applied, build OK. Nothing committed."
