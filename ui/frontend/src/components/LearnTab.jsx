// LearnTab: the LEARN tab.
//
// Two views:
//  - Lessons: structured lessons in seven areas (learning/curriculum), with a
//    macOS / Linux / Compare selector, official references, a quiz,
//    exercises checked by Ask AI, an "Ask AI about this lesson" panel and
//    progress. Served by GET /api/v1/learn/curriculum | /lesson?id= and
//    GET/PUT /api/v1/learn/progress (ui/backend/ai/learn_curriculum.go); the
//    tutor uses POST /api/v1/ai/chat with "learn" (ui/backend/ai/teaching.go).
//  - Library: browse and search what RunShore has learned (docs/,
//    patch_scripts/), served by GET /api/v1/learn/index | /doc | /search.
// Read-only apart from the learner's own progress. Markdown is rendered as
// React elements only, never as raw HTML; only http(s) links are clickable.
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

const API = `${BACKEND_ORIGIN}/api/v1/learn`;
const AI_URL = `${BACKEND_ORIGIN}/api/v1/ai/chat`;
const AI_TIMEOUT_MS = 180000;
const VIEW_KEY = "dbplat.learn.view";
const SANS = "var(--font-sans)";
const MONO = '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace';
const C = { text: "#EBEEF1", muted: "#A4AAB3", faint: "#767E89", border: "#313742", accent: "#4B8DCC", sel: "#2A3442", code: "#171A21", link: "#7DB3E8", ok: "#34D399", warn: "#F59E0B", bad: "#F87171" };
const ENVS = [{ id: "macos", label: "macOS" }, { id: "linux", label: "Linux" }, { id: "compare", label: "Compare" }];
const ENV_LABEL = { macos: "macOS", linux: "Linux" };
const KIND_STYLE = {
  "read-only": { color: "#22C55E", background: "#102F23" },
  configuration: { color: "#FBBF24", background: "#3A2E12" },
  "state-changing": { color: "#FB923C", background: "#3B2414" },
  destructive: { color: "#F87171", background: "#451F25" },
};

// ---- small, safe Markdown renderer -------------------------------------
const isWebLink = (url) => /^https?:\/\//i.test(url);

function link(url, label, key) {
  return <a key={key} href={url} target="_blank" rel="noopener noreferrer" style={{ color: C.link }}>{label}</a>;
}

function inline(text, keyBase) {
  // `code`, **bold**, [label](url) and bare https:// links. Everything else is plain text.
  const out = [];
  const re = /(`[^`]+`)|(\*\*[^*]+\*\*)|(\[[^\]]+\]\([^)\s]+\))|(https?:\/\/[^\s)<>"]+[^\s)<>".,;:!?])/g;
  let last = 0;
  let m;
  let i = 0;
  while ((m = re.exec(text)) !== null) {
    if (m.index > last) out.push(text.slice(last, m.index));
    const tok = m[0];
    const k = `${keyBase}-${i++}`;
    if (tok.startsWith("`")) {
      out.push(<code key={k} style={{ fontFamily: MONO, fontSize: "10.5px", background: C.code, border: `1px solid ${C.border}`, borderRadius: "3px", padding: "0 4px" }}>{tok.slice(1, -1)}</code>);
    } else if (tok.startsWith("**")) {
      out.push(<strong key={k} style={{ color: C.text }}>{tok.slice(2, -2)}</strong>);
    } else if (tok.startsWith("[")) {
      const label = tok.slice(1, tok.indexOf("]"));
      const url = tok.slice(tok.indexOf("(") + 1, -1);
      out.push(isWebLink(url) ? link(url, label, k) : <span key={k}>{label} <span style={{ color: C.faint }}>({url})</span></span>);
    } else {
      out.push(link(tok, tok, k));
    }
    last = m.index + tok.length;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}

const ENV_OPEN = /^:::\s*(macos|linux)\s*$/;

// Markdown renders a document. env (lessons only) filters ::: macos / ::: linux
// blocks: "macos" or "linux" shows that one, "compare" shows both side by side.
function Markdown({ text, env }) {
  const blocks = [];
  const lines = String(text || "").replace(/\r\n/g, "\n").split("\n");
  let i = 0;
  let k = 0;
  if (lines[0] === "---") { // skip front matter
    const end = lines.indexOf("---", 1);
    if (end > 0) i = end + 1;
  }
  // readEnvBlock returns { env, body, next } for a block starting at line n.
  const readEnvBlock = (n) => {
    const which = ENV_OPEN.exec(lines[n].trim())[1];
    const body = [];
    let j = n + 1;
    let fence = false;
    while (j < lines.length) {
      const t = lines[j].trim();
      if (t.startsWith("```")) fence = !fence;
      if (!fence && t === ":::") break;
      body.push(lines[j]);
      j++;
    }
    return { env: which, body: body.join("\n"), next: j + 1 };
  };
  while (i < lines.length) {
    const line = lines[i];
    const t = line.trim();
    if (ENV_OPEN.test(t)) {
      const group = [];
      let n = i;
      while (n < lines.length && ENV_OPEN.test(lines[n].trim())) {
        const b = readEnvBlock(n);
        group.push(b);
        n = b.next;
        while (n < lines.length && lines[n].trim() === "" && n + 1 < lines.length && ENV_OPEN.test(lines[n + 1].trim())) n++;
      }
      i = n;
      const shown = !env || env === "compare" ? group : group.filter((b) => b.env === env);
      if (shown.length) {
        // Every platform section is labelled, and re-mounted when the choice
        // changes (the key includes env) so the highlight animation replays.
        blocks.push(
          <div key={k++} style={{ display: "flex", flexWrap: "wrap", gap: "8px", margin: "4px 0 10px" }}>
            {shown.map((b, n2) => (
              <div key={`${n2}-${b.env}-${env || "all"}`} data-env-block={b.env} className={env ? "rs-env-flash" : undefined} style={{ flex: "1 1 260px", minWidth: 0, border: `1px solid ${C.border}`, borderLeft: `2px solid ${b.env === "macos" ? "#A78BFA" : "#F59E0B"}`, borderRadius: "4px", padding: "6px 10px", background: "#1D2029" }}>
                <div style={{ fontSize: "10px", letterSpacing: "0.08em", textTransform: "uppercase", color: b.env === "macos" ? "#A78BFA" : "#F59E0B", marginBottom: "4px" }}>{ENV_LABEL[b.env]}</div>
                <Markdown text={b.body} />
              </div>
            ))}
          </div>,
        );
      }
      continue;
    }
    if (t.startsWith("```")) {
      const body = [];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith("```")) body.push(lines[i++]);
      i++;
      blocks.push(<pre key={k++} style={{ fontFamily: MONO, fontSize: "10.5px", background: C.code, border: `1px solid ${C.border}`, borderRadius: "4px", padding: "8px 10px", overflowX: "auto", whiteSpace: "pre", margin: "6px 0 10px" }}>{body.join("\n")}</pre>);
      continue;
    }
    const h = /^(#{1,4})\s+(.*)$/.exec(t);
    if (h) {
      const size = { 1: "15px", 2: "13px", 3: "12px", 4: "11px" }[h[1].length];
      blocks.push(<div key={k++} style={{ fontSize: size, fontWeight: 500, color: C.text, margin: h[1].length === 1 ? "0 0 8px" : "14px 0 6px" }}>{inline(h[2], `h${k}`)}</div>);
      i++;
      continue;
    }
    if (t.startsWith("|")) {
      const rows = [];
      while (i < lines.length && lines[i].trim().startsWith("|")) rows.push(lines[i++].trim());
      const cells = (r) => r.replace(/^\||\|$/g, "").split("|").map((c) => c.trim());
      const body = rows.filter((r) => !/^\|[\s:|-]+\|$/.test(r));
      const [head, ...rest] = body;
      blocks.push(
        <div key={k++} style={{ overflowX: "auto", margin: "6px 0 10px" }}>
          <table style={{ borderCollapse: "collapse", fontSize: "10.5px" }}>
            <thead><tr>{cells(head || "").map((c, n) => <th key={n} style={{ textAlign: "left", color: C.text, borderBottom: `1px solid ${C.border}`, padding: "4px 10px 4px 0", fontWeight: 500 }}>{inline(c, `th${k}-${n}`)}</th>)}</tr></thead>
            <tbody>{rest.map((r, rn) => <tr key={rn}>{cells(r).map((c, n) => <td key={n} style={{ borderBottom: `1px solid ${C.border}`, padding: "4px 10px 4px 0", verticalAlign: "top" }}>{inline(c, `td${k}-${rn}-${n}`)}</td>)}</tr>)}</tbody>
          </table>
        </div>,
      );
      continue;
    }
    if (/^([-*]|\d+\.)\s+/.test(t)) {
      const items = [];
      const ordered = /^\d+\./.test(t);
      while (i < lines.length && /^([-*]|\d+\.)\s+/.test(lines[i].trim())) {
        items.push(lines[i].trim().replace(/^([-*]|\d+\.)\s+/, ""));
        i++;
      }
      const List = ordered ? "ol" : "ul";
      blocks.push(<List key={k++} style={{ margin: "4px 0 10px", paddingLeft: "20px" }}>{items.map((it, n) => <li key={n} style={{ margin: "2px 0" }}>{inline(it, `li${k}-${n}`)}</li>)}</List>);
      continue;
    }
    if (t === "" || /^(-{3,}|\*{3,})$/.test(t)) {
      i++;
      continue;
    }
    const para = [];
    while (i < lines.length && lines[i].trim() !== "" && !/^(#{1,4}\s|```|\||[-*]\s|\d+\.\s|:::)/.test(lines[i].trim())) para.push(lines[i++].trim());
    if (!para.length) { i++; continue; }
    blocks.push(<p key={k++} style={{ margin: "0 0 8px" }}>{inline(para.join(" "), `p${k}`)}</p>);
  }
  return <div>{blocks}</div>;
}

// ---- shared helpers ------------------------------------------------------
async function getJSON(url) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(r.status === 404 ? "not-found" : `HTTP ${r.status}`);
  return r.json();
}

async function putProgress(body) {
  const r = await fetch(`${API}/progress`, { method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(data.error || `HTTP ${r.status}`);
  return data;
}

// askTutor posts to Ask AI in tutor mode and returns { text, citations, error }.
async function askTutor({ message, history, learn }) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), AI_TIMEOUT_MS);
  try {
    const r = await fetch(AI_URL, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ message, history, learn }), signal: controller.signal });
    const data = await r.json().catch(() => ({}));
    if (!r.ok) {
      const hint = r.status === 503 ? " -- add your Anthropic API key in ADMIN (Anthropic API Key). No restart needed." : "";
      return { error: `${data.error || `HTTP ${r.status}`}${hint}` };
    }
    const citations = Array.isArray(data.citations) ? data.citations.filter((c) => c && isWebLink(String(c.url || ""))) : [];
    return { text: data.reply || "(no answer)", citations, webSearch: data.web_search, model: data.model };
  } catch (e) {
    return { error: e.name === "AbortError" ? "Ask AI took too long to answer. Try a shorter question." : `Could not reach Ask AI (${e.message}). Is the backend running on port 8080?` };
  } finally {
    clearTimeout(timer);
  }
}

const smallBtn = (on) => ({ background: on ? C.sel : "transparent", color: on ? C.text : C.muted, border: `1px solid ${on ? C.accent : C.border}`, borderRadius: "4px", padding: "3px 9px", fontFamily: SANS, fontSize: "10.5px", cursor: "pointer" });
const actionBtn = { background: "#263244", color: C.text, border: `1px solid ${C.accent}`, borderRadius: "4px", padding: "5px 11px", fontFamily: SANS, fontSize: "11px", cursor: "pointer" };
const section = { borderTop: `1px solid ${C.border}`, marginTop: "16px", paddingTop: "10px" };
const sectionTitle = { fontSize: "11px", letterSpacing: "0.06em", textTransform: "uppercase", color: C.faint, marginBottom: "8px" };

function Citations({ items, webSearch }) {
  if (!items || !items.length) {
    return webSearch === "off" || webSearch === "unavailable"
      ? <div style={{ color: C.faint, fontSize: "10px", marginTop: "4px" }}>Web search is {webSearch}; links in the answer come from the lesson's references or the model.</div>
      : null;
  }
  return (
    <div style={{ color: C.muted, fontSize: "10px", marginTop: "6px" }}>
      From the web:{" "}
      {items.map((c, i) => <span key={c.url}>{i > 0 && " · "}{link(c.url, c.title || c.url, c.url)}</span>)}
    </div>
  );
}

// ---- lesson: quiz ----------------------------------------------------------
// Quiz, Exercises and LessonTutor live inside LessonView, which is keyed by the
// lesson id: moving to another lesson gives them fresh state.
function Quiz({ lesson, onScore }) {
  const [picked, setPicked] = useState({});
  const [checked, setChecked] = useState(false);
  const score = lesson.quiz.filter((q) => picked[q.id] === q.answer).length;
  const check = () => { setChecked(true); onScore(score, lesson.quiz.length); };
  return (
    <div style={section}>
      <div style={sectionTitle}>Check your understanding</div>
      {lesson.quiz.map((q, n) => (
        <div key={q.id} style={{ marginBottom: "10px" }}>
          <div style={{ color: C.text, marginBottom: "4px" }}>{n + 1}. {inline(q.question, `q${q.id}`)}</div>
          {q.options.map((opt, oi) => {
            const right = checked && oi === q.answer;
            const wrong = checked && picked[q.id] === oi && oi !== q.answer;
            return (
              <label key={oi} style={{ display: "flex", gap: "6px", alignItems: "flex-start", padding: "2px 0", color: right ? C.ok : wrong ? C.bad : C.muted, cursor: checked ? "default" : "pointer" }}>
                <input type="radio" name={`${lesson.id}-${q.id}`} disabled={checked} checked={picked[q.id] === oi} onChange={() => setPicked((p) => ({ ...p, [q.id]: oi }))} style={{ marginTop: "3px" }} />
                <span>{inline(opt, `o${q.id}-${oi}`)}{right ? "  ✓" : wrong ? "  ✗" : ""}</span>
              </label>
            );
          })}
          {checked && <div style={{ color: C.muted, fontSize: "10.5px", margin: "3px 0 0 20px" }}>{inline(q.explanation, `x${q.id}`)}</div>}
        </div>
      ))}
      {!checked ? (
        <button type="button" style={actionBtn} disabled={Object.keys(picked).length < lesson.quiz.length} onClick={check}>
          Check answers ({Object.keys(picked).length}/{lesson.quiz.length} answered)
        </button>
      ) : (
        <div style={{ display: "flex", gap: "10px", alignItems: "center" }}>
          <span style={{ color: score === lesson.quiz.length ? C.ok : C.warn }}>{score} of {lesson.quiz.length} correct</span>
          <button type="button" style={smallBtn(false)} onClick={() => { setPicked({}); setChecked(false); }}>Try again</button>
        </div>
      )}
    </div>
  );
}

// ---- lesson: exercises (checked by Ask AI in tutor mode) -------------------
function Exercises({ lesson, env }) {
  const [answers, setAnswers] = useState({});
  const [results, setResults] = useState({});
  const [busy, setBusy] = useState("");
  const check = async (ex) => {
    const answer = (answers[ex.id] || "").trim();
    if (!answer) return;
    setBusy(ex.id);
    const r = await askTutor({ message: answer, history: [], learn: { lesson: lesson.id, environment: env, mode: "check", exercise: ex.id } });
    setResults((p) => ({ ...p, [ex.id]: r }));
    setBusy("");
  };
  if (!lesson.exercises.length) return null;
  return (
    <div style={section}>
      <div style={sectionTitle}>Exercises</div>
      {lesson.exercises.map((ex) => {
        const r = results[ex.id];
        return (
          <div key={ex.id} style={{ marginBottom: "14px" }}>
            <div style={{ display: "flex", gap: "8px", alignItems: "center", marginBottom: "4px" }}>
              <span style={{ color: C.text, fontWeight: 500 }}>{ex.id}. {ex.title}</span>
              <span style={{ ...(KIND_STYLE[ex.kind] || {}), fontSize: "10px", padding: "1px 7px", borderRadius: "10px" }}>{ex.kind}</span>
            </div>
            <Markdown text={ex.task} env={env} />
            <textarea
              value={answers[ex.id] || ""}
              onChange={(e) => setAnswers((p) => ({ ...p, [ex.id]: e.target.value }))}
              placeholder="Your answer: commands, output and explanation. Do not paste passwords or keys."
              rows={4}
              style={{ width: "100%", boxSizing: "border-box", background: C.code, color: C.text, border: `1px solid ${C.border}`, borderRadius: "4px", padding: "6px 8px", fontFamily: MONO, fontSize: "10.5px", resize: "vertical" }}
            />
            <div style={{ display: "flex", gap: "8px", alignItems: "center", marginTop: "4px" }}>
              <button type="button" style={actionBtn} disabled={busy !== "" || !(answers[ex.id] || "").trim()} onClick={() => check(ex)}>
                {busy === ex.id ? "Ask AI is checking..." : "Check my answer with Ask AI"}
              </button>
              <span style={{ color: C.faint, fontSize: "10px" }}>Ask AI explains what is right, what is missing and why.</span>
            </div>
            {r && (
              <div style={{ marginTop: "8px", padding: "8px 10px", border: `1px solid ${C.border}`, borderRadius: "4px", background: "#1D2029" }}>
                {r.error ? <div style={{ color: C.warn }}>{r.error}</div> : <><Markdown text={r.text} /><Citations items={r.citations} webSearch={r.webSearch} /></>}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}

// ---- lesson: Ask AI about this lesson -------------------------------------
const PROMPTS = [
  "Explain this lesson in more depth, step by step.",
  "Show me an original practical example and walk me through it line by line.",
  "What are the most common mistakes with this, and how do I troubleshoot them?",
  "How does this relate to RunShore? Show me where in the repository.",
];

function LessonTutor({ lesson, env }) {
  const [turns, setTurns] = useState([]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const send = async (text) => {
    const message = String(text || "").trim();
    if (!message || busy) return;
    const history = turns.filter((t) => !t.error).slice(-12).map((t) => ({ role: t.role, content: t.content }));
    setTurns((p) => [...p, { role: "user", content: message }]);
    setInput("");
    setBusy(true);
    const r = await askTutor({ message, history, learn: { lesson: lesson.id, environment: env, mode: "ask" } });
    setTurns((p) => [...p, r.error ? { role: "assistant", content: r.error, error: true } : { role: "assistant", content: r.text, citations: r.citations, webSearch: r.webSearch }]);
    setBusy(false);
  };
  return (
    <div style={section}>
      <div style={sectionTitle}>Ask AI about this lesson</div>
      <div style={{ display: "flex", flexWrap: "wrap", gap: "6px", marginBottom: "8px" }}>
        {PROMPTS.map((p) => <button key={p} type="button" style={smallBtn(false)} disabled={busy} onClick={() => send(p)}>{p}</button>)}
      </div>
      {turns.map((t, n) => (
        <div key={n} style={{ margin: "6px 0", padding: "6px 10px", borderLeft: `2px solid ${t.role === "user" ? C.accent : t.error ? C.warn : C.ok}`, background: t.role === "user" ? "transparent" : "#1D2029" }}>
          <div style={{ fontSize: "10px", color: C.faint, marginBottom: "2px" }}>{t.role === "user" ? "You" : "Ask AI"}</div>
          {t.error ? <div style={{ color: C.warn }}>{t.content}</div> : t.role === "user" ? <div style={{ whiteSpace: "pre-wrap" }}>{t.content}</div> : <><Markdown text={t.content} /><Citations items={t.citations} webSearch={t.webSearch} /></>}
        </div>
      ))}
      {busy && <div style={{ color: C.faint, margin: "6px 0" }}>Ask AI is answering...</div>}
      <div style={{ display: "flex", gap: "6px", marginTop: "6px" }}>
        <input
          type="text"
          value={input}
          onChange={(e) => setInput(e.target.value)}
          onKeyDown={(e) => { if (e.key === "Enter") send(input); }}
          placeholder={`Ask about "${lesson.title}" (${env === "compare" ? "macOS and Linux" : ENV_LABEL[env]})`}
          style={{ flex: 1, background: C.code, color: C.text, border: `1px solid ${C.border}`, borderRadius: "4px", padding: "6px 9px", fontFamily: SANS, fontSize: "11px", outline: "none" }}
        />
        <button type="button" style={actionBtn} disabled={busy || !input.trim()} onClick={() => send(input)}>Ask</button>
      </div>
      <div style={{ color: C.faint, fontSize: "10px", marginTop: "4px" }}>Ask AI is read-only: it explains and checks, it never changes your systems. Answers cite official documentation.</div>
    </div>
  );
}

// ---- lesson: what the macOS / Linux / Compare choice changes -------------------
const ENV_FLASH_CSS = "@keyframes rsEnvFlash{0%{box-shadow:0 0 0 2px rgba(125,179,232,.85)}100%{box-shadow:0 0 0 0 rgba(125,179,232,0)}}.rs-env-flash{animation:rsEnvFlash 1.6s ease-out}";

function EnvBanner({ body, env, container }) {
  const count = (which) => (String(body).match(new RegExp(`^:::\\s*${which}\\s*$`, "gm")) || []).length;
  const mac = count("macos");
  const linux = count("linux");
  const goFirst = () => {
    const el = container.current && container.current.querySelector("[data-env-block]");
    if (el) el.scrollIntoView({ behavior: "smooth", block: "center" });
  };
  let text;
  if (mac + linux === 0) {
    text = "This lesson has no separate macOS and Linux sections: everything in it applies to the system it names.";
  } else if (env === "compare") {
    text = `Comparing macOS and Linux: ${Math.max(mac, linux)} section${Math.max(mac, linux) === 1 ? "" : "s"} below show both side by side. The rest of the lesson is the same for both.`;
  } else {
    const n = env === "linux" ? linux : mac;
    text = `Showing ${ENV_LABEL[env]}: ${n} section${n === 1 ? "" : "s"} below ${n === 1 ? "is" : "are"} for ${ENV_LABEL[env]} (marked ${ENV_LABEL[env].toUpperCase()}). The rest of the lesson is the same for both unless it says otherwise.`;
  }
  return (
    <div role="status" aria-live="polite" style={{ display: "flex", gap: "10px", alignItems: "center", margin: "10px 0 0", padding: "6px 10px", border: `1px solid ${C.border}`, borderLeft: `2px solid ${env === "linux" ? "#F59E0B" : env === "compare" ? C.link : "#A78BFA"}`, borderRadius: "4px", background: "#1D2029", color: C.muted, fontSize: "10.5px" }}>
      <style>{ENV_FLASH_CSS}</style>
      <span style={{ flex: 1 }}>{text}</span>
      {mac + linux > 0 && <button type="button" style={smallBtn(false)} onClick={goFirst}>Go to first &rsaquo;</button>}
    </div>
  );
}

// ---- lesson view -------------------------------------------------------------
function LessonView({ id, env, progress, onProgress, onOpen }) {
  const [lesson, setLesson] = useState(null);
  const [error, setError] = useState("");
  const [saveError, setSaveError] = useState("");
  const top = useRef(null);
  // LessonView is keyed by lesson id, so its state starts fresh per lesson.
  useEffect(() => {
    getJSON(`${API}/lesson?id=${encodeURIComponent(id)}`)
      .then((l) => { setLesson(l); if (top.current) top.current.scrollIntoView({ block: "start" }); })
      .catch(() => setError("This lesson could not be opened."));
  }, [id]);
  const state = progress.lessons ? progress.lessons[id] : undefined;
  const save = (body) => onProgress({ lesson: id, ...body }).then(() => setSaveError("")).catch((e) => setSaveError(`Progress not saved: ${e.message}`));
  useEffect(() => {
    if (lesson && !state) save({ status: "started" });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [lesson]);

  if (error) return <div style={{ color: C.warn }}>{error}</div>;
  if (!lesson) return <div style={{ color: C.faint }}>Loading...</div>;
  return (
    <div ref={top}>
      <div style={{ color: C.faint, fontSize: "10px", marginBottom: "4px" }}>{lesson.area_title} &rsaquo; {lesson.subject_title}</div>
      <div style={{ fontSize: "15px", fontWeight: 500, color: C.text }}>{lesson.title}</div>
      <div style={{ color: C.faint, fontSize: "10px", margin: "3px 0 10px" }}>
        {lesson.level} &middot; about {lesson.minutes} min
        {lesson.environments.length > 0 && <> &middot; showing {env === "compare" ? "macOS and Linux" : ENV_LABEL[env]}</>}
        {state && <> &middot; <span style={{ color: state.status === "completed" ? C.ok : state.status === "review" ? C.warn : C.muted }}>{state.status}</span></>}
      </div>

      <div style={{ display: "flex", flexWrap: "wrap", gap: "16px", marginBottom: "6px" }}>
        <div style={{ flex: "1 1 260px" }}>
          <div style={sectionTitle}>You will be able to</div>
          <ul style={{ margin: 0, paddingLeft: "18px" }}>{lesson.objectives.map((o, n) => <li key={n}>{inline(o, `ob${n}`)}</li>)}</ul>
        </div>
        {lesson.prerequisites.length > 0 && (
          <div style={{ flex: "1 1 200px" }}>
            <div style={sectionTitle}>Before you start</div>
            <ul style={{ margin: 0, paddingLeft: "18px", color: C.muted }}>{lesson.prerequisites.map((p, n) => <li key={n}>{inline(p, `pr${n}`)}</li>)}</ul>
          </div>
        )}
      </div>

      {/* The header above already shows the title: drop the body's own "# Title" line. */}
      <EnvBanner body={lesson.body} env={env} container={top} />
      <div style={section}><Markdown text={lesson.body.replace(/^#\s+[^\n]*\n?/, "")} env={env} /></div>

      <div style={section}>
        <div style={sectionTitle}>Official documentation</div>
        <ul style={{ margin: 0, paddingLeft: "18px" }}>
          {lesson.references.map((r) => (
            <li key={r.url} style={{ margin: "3px 0" }}>
              {link(r.url, r.title, r.url)} <span style={{ color: C.faint }}>&mdash; {r.owner}</span>
              {r.note && <div style={{ color: C.faint, fontSize: "10px" }}>{inline(r.note, `rn${r.url}`)}</div>}
            </li>
          ))}
        </ul>
        {lesson.supplementary.length > 0 && (
          <>
            <div style={{ ...sectionTitle, marginTop: "8px" }}>Supplementary (not official)</div>
            <ul style={{ margin: 0, paddingLeft: "18px" }}>{lesson.supplementary.map((r) => <li key={r.url}>{link(r.url, r.title, r.url)} <span style={{ color: C.faint }}>&mdash; {r.owner}</span></li>)}</ul>
          </>
        )}
      </div>

      {lesson.quiz.length > 0 && <Quiz lesson={lesson} onScore={(score, total) => save({ status: state && state.status === "completed" ? "completed" : "started", quiz_score: score, quiz_total: total })} />}
      <Exercises lesson={lesson} env={env} />
      <LessonTutor lesson={lesson} env={env} />

      <div style={{ ...section, display: "flex", flexWrap: "wrap", gap: "8px", alignItems: "center" }}>
        <button type="button" style={actionBtn} onClick={() => save({ status: "completed", ...(state && state.quiz_score !== undefined ? { quiz_score: state.quiz_score, quiz_total: state.quiz_total } : {}) })}>Mark complete</button>
        <button type="button" style={smallBtn(false)} onClick={() => save({ status: "review" })}>Review later</button>
        <button type="button" style={smallBtn(false)} onClick={() => save({ status: "reset" })}>Reset progress</button>
        <span style={{ flex: 1 }} />
        {lesson.previous && <button type="button" style={smallBtn(false)} onClick={() => onOpen(lesson.previous)}>&lsaquo; Previous</button>}
        {lesson.next && <button type="button" style={actionBtn} onClick={() => onOpen(lesson.next)}>Next lesson &rsaquo;</button>}
      </div>
      {state && state.quiz_score !== undefined && <div style={{ color: C.faint, fontSize: "10px", marginTop: "4px" }}>Last quiz: {state.quiz_score} of {state.quiz_total}</div>}
      {saveError && <div style={{ color: C.warn, fontSize: "10px", marginTop: "4px" }}>{saveError}</div>}
    </div>
  );
}

// ---- lessons view --------------------------------------------------------------
function LessonsView() {
  const [areas, setAreas] = useState(null);
  const [loadError, setLoadError] = useState("");
  const [progress, setProgress] = useState({ environment: "macos", lessons: {} });
  const [selected, setSelected] = useState(null);
  const [openSubjects, setOpenSubjects] = useState({ "operating-systems/macos": true });

  useEffect(() => {
    getJSON(`${API}/curriculum`)
      .then((d) => setAreas(d.areas || []))
      .catch((e) => setLoadError(e.message === "not-found"
        ? "Lessons need the updated backend and the learning/ folder. Restart the app (scripts/runtime/manage-stack.sh full) and reopen this tab."
        : `Could not load the lessons (${e.message}). Is the backend running on port 8080?`));
    getJSON(`${API}/progress`).then((p) => setProgress({ environment: p.environment || "macos", lessons: p.lessons || {} })).catch(() => {});
  }, []);

  const updateProgress = useCallback((body) => putProgress(body).then((p) => { setProgress({ environment: p.environment || "macos", lessons: p.lessons || {} }); return p; }), []);
  const setEnv = (env) => {
    setProgress((p) => ({ ...p, environment: env }));
    putProgress({ environment: env }).catch(() => {});
  };
  const env = progress.environment || "macos";

  const totals = useMemo(() => {
    let all = 0;
    let done = 0;
    for (const a of areas || []) for (const s of a.subjects) for (const l of s.lessons) {
      all++;
      if (progress.lessons[l.id] && progress.lessons[l.id].status === "completed") done++;
    }
    return { all, done };
  }, [areas, progress]);

  const open = (id) => {
    setSelected(id);
    const [a, s] = id.split("/");
    setOpenSubjects((p) => ({ ...p, [`${a}/${s}`]: true }));
  };
  const mark = (id) => {
    const st = progress.lessons[id] && progress.lessons[id].status;
    return st === "completed" ? { t: "✓", c: C.ok } : st === "review" ? { t: "↻", c: C.warn } : st === "started" ? { t: "•", c: C.accent } : { t: "", c: C.faint };
  };
  const rowStyle = (on) => ({ display: "flex", gap: "6px", width: "100%", textAlign: "left", background: on ? C.sel : "transparent", border: "none", borderLeft: `2px solid ${on ? C.accent : "transparent"}`, color: on ? C.text : C.muted, padding: "4px 8px 4px 18px", cursor: "pointer", fontFamily: SANS, fontSize: "11px", lineHeight: 1.35 });

  if (loadError) return <div style={{ color: C.warn, padding: "12px 0" }}>{loadError}</div>;
  if (!areas) return <div style={{ color: C.faint }}>Loading lessons...</div>;
  return (
    <div style={{ display: "flex", gap: "10px", flex: 1, minHeight: "420px" }}>
      <div style={{ width: "34%", minWidth: "230px", position: "relative", borderRight: `1px solid ${C.border}` }}>
        <div style={{ position: "absolute", inset: 0, overflowY: "auto", paddingRight: "6px" }}>
          <div style={{ display: "flex", flexWrap: "wrap", gap: "4px", alignItems: "center", padding: "2px 8px 8px" }} role="group" aria-label="Command-line environment">
            <span style={{ color: C.faint, fontSize: "10px", marginRight: "4px", whiteSpace: "nowrap" }}>Examples for</span>
            {ENVS.map((e) => <button key={e.id} type="button" aria-pressed={env === e.id} style={smallBtn(env === e.id)} onClick={() => setEnv(e.id)}>{e.label}</button>)}
          </div>
          <div style={{ color: C.faint, fontSize: "10px", padding: "0 8px 8px" }}>{totals.done} of {totals.all} lessons completed</div>
          {areas.map((a) => (
            <div key={a.id} style={{ marginBottom: "10px" }}>
              <div style={{ color: C.text, fontSize: "10px", letterSpacing: "0.06em", textTransform: "uppercase", padding: "4px 8px" }} title={a.summary}>{a.title}</div>
              {a.subjects.map((s) => {
                const key = `${a.id}/${s.id}`;
                const isOpen = !!openSubjects[key];
                const planned = s.status !== "available";
                return (
                  <div key={key}>
                    <button
                      type="button"
                      onClick={() => !planned && setOpenSubjects((p) => ({ ...p, [key]: !isOpen }))}
                      title={s.summary}
                      style={{ display: "flex", width: "100%", gap: "6px", alignItems: "baseline", textAlign: "left", background: "transparent", border: "none", color: planned ? C.faint : C.muted, padding: "3px 8px", cursor: planned ? "default" : "pointer", fontFamily: SANS, fontSize: "11px" }}
                    >
                      <span style={{ width: "10px", color: C.faint }}>{planned ? "" : isOpen ? "▾" : "▸"}</span>
                      <span style={{ flex: 1 }}>{s.title}</span>
                      <span style={{ fontSize: "10px", color: C.faint }}>{planned ? "planned" : `${s.lessons.length} lesson${s.lessons.length === 1 ? "" : "s"}`}</span>
                    </button>
                    {planned && <div style={{ padding: "0 8px 4px 24px", fontSize: "10px" }}>{link(s.official.url, `${s.official.owner}: ${s.official.title}`, s.official.url)}</div>}
                    {!planned && isOpen && s.lessons.map((l) => {
                      const m = mark(l.id);
                      return (
                        <button key={l.id} type="button" style={rowStyle(selected === l.id)} onClick={() => open(l.id)} title={l.summary}>
                          <span style={{ width: "10px", color: m.c }}>{m.t}</span>
                          <span style={{ flex: 1 }}>{l.title}</span>
                          <span style={{ fontSize: "10px", color: C.faint }}>{l.minutes} min</span>
                        </button>
                      );
                    })}
                  </div>
                );
              })}
            </div>
          ))}
        </div>
      </div>
      <div style={{ flex: 1, minWidth: 0, position: "relative" }}>
        <div style={{ position: "absolute", inset: 0, overflowY: "auto", paddingRight: "6px", lineHeight: 1.55, color: "#D5D9DF" }}>
          {selected ? (
            <LessonView key={selected} id={selected} env={env} progress={progress} onProgress={updateProgress} onOpen={open} />
          ) : (
            <div style={{ color: C.muted, paddingTop: "4px" }}>
              <div style={{ fontSize: "13px", fontWeight: 500, color: C.text, marginBottom: "6px" }}>Learn the technology behind RunShore</div>
              <p style={{ margin: "0 0 8px" }}>Lessons in seven areas, from the macOS and Linux command line to databases, observability and RunShore itself. Each lesson explains the ideas in plain words, shows original examples, links to the official documentation, and ends with a quiz and exercises that Ask AI checks for you.</p>
              <p style={{ margin: "0 0 8px" }}>Choose macOS, Linux or Compare above: command examples follow your choice. Subjects marked "planned" link to their official documentation until their lessons are written.</p>
              <button type="button" style={actionBtn} onClick={() => open("operating-systems/macos/01-terminal-and-shells")}>Start with the first lesson &rsaquo;</button>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

// ---- library view (unchanged behaviour) -------------------------------------
function LibraryView() {
  const [index, setIndex] = useState({ documents: [], hidden: 0 });
  const [loadError, setLoadError] = useState("");
  const [query, setQuery] = useState("");
  const [hits, setHits] = useState(null);
  const [selected, setSelected] = useState(null);
  const [doc, setDoc] = useState(null);
  const [docError, setDocError] = useState("");
  const timer = useRef(null);

  useEffect(() => {
    getJSON(`${API}/index`)
      .then((d) => {
        const seen = new Set();
        const documents = (d.documents || []).filter((x) => {
          const key = `${x.title}\n${x.bytes}`;
          if (seen.has(key)) return false;
          seen.add(key);
          return true;
        });
        setIndex({ documents, hidden: d.hidden || 0 });
      })
      .catch((e) => setLoadError(e.message === "not-found"
        ? "Learn needs the updated backend. Restart the app (scripts/runtime/manage-stack.sh full) and reopen this tab."
        : `Could not load the library (${e.message}). Is the backend running on port 8080?`));
  }, []);

  useEffect(() => {
    clearTimeout(timer.current);
    const q = query.trim();
    if (!q) return undefined;
    timer.current = setTimeout(() => {
      getJSON(`${API}/search?q=${encodeURIComponent(q)}`)
        .then((d) => {
          const seen = new Set();
          setHits((d.results || []).filter((h) => {
            const key = `${h.heading || ""}\n${h.text || ""}`;
            if (seen.has(key)) return false;
            seen.add(key);
            return true;
          }));
        })
        .catch(() => setHits([]));
    }, 300);
    return () => clearTimeout(timer.current);
  }, [query]);

  // Typing resets the results and the open document at once (an event, not an effect).
  const changeQuery = (value) => {
    setQuery(value);
    if (!value.trim()) { setHits(null); return; }
    setSelected(null);
    setDoc(null);
    setDocError("");
  };

  const open = (file, excerpt) => {
    setSelected(file);
    setDocError("");
    if (excerpt !== undefined) { // a search result the reading pane cannot open (scripts, tools)
      setDoc({ file, title: file, group: "Search result", text: "```\n" + excerpt + "\n```" });
      return;
    }
    setDoc(null);
    getJSON(`${API}/doc?file=${encodeURIComponent(file)}`)
      .then(setDoc)
      .catch(() => setDocError("This document could not be opened."));
  };

  const groups = useMemo(() => {
    const g = [];
    for (const d of index.documents) {
      if (!g.length || g[g.length - 1].name !== d.group) g.push({ name: d.group, docs: [] });
      g[g.length - 1].docs.push(d);
    }
    return g;
  }, [index]);

  const rowStyle = (on) => ({ display: "block", width: "100%", textAlign: "left", background: on ? C.sel : "transparent", border: "none", borderLeft: `2px solid ${on ? C.accent : "transparent"}`, color: on ? C.text : C.muted, padding: "5px 8px", cursor: "pointer", fontFamily: SANS, fontSize: "11px", lineHeight: 1.35 });

  return (
    <>
      <div style={{ display: "flex", alignItems: "center", gap: "10px" }}>
        <input
          type="search"
          value={query}
          onChange={(e) => changeQuery(e.target.value)}
          placeholder="Search fixes, incidents and guides (e.g. PXC crash, minikube, Splunk HEC)"
          style={{ flex: 1, background: C.code, color: C.text, border: `1px solid ${C.border}`, borderRadius: "4px", padding: "7px 10px", fontFamily: SANS, fontSize: "11px", outline: "none" }}
        />
        <span style={{ color: C.faint, whiteSpace: "nowrap" }}>
          {hits ? `${hits.length} result${hits.length === 1 ? "" : "s"}` : `${index.documents.length} documents`}
        </span>
      </div>

      {loadError ? (
        <div style={{ color: "#F59E0B", padding: "12px 0" }}>{loadError}</div>
      ) : (
        <div style={{ display: "flex", gap: "10px", flex: 1, minHeight: "420px" }}>
          <div style={{ width: "36%", minWidth: "220px", position: "relative", borderRight: `1px solid ${C.border}` }}>
          <div style={{ position: "absolute", inset: 0, overflowY: "auto", paddingRight: "6px" }}>
            {hits ? (
              hits.length === 0 ? <div style={{ color: C.faint, padding: "6px 8px" }}>No matches. Try a component name, a symptom or an exact error.</div> :
                hits.map((h, n) => (
                  <button key={`${h.file}-${h.line_start}-${n}`} type="button" style={rowStyle(selected === h.file)} onClick={() => (h.openable ? open(h.file) : open(h.file, h.text))}>
                    <div style={{ color: C.text }}>{h.heading || h.file.split("/").pop()}</div>
                    <div style={{ color: C.faint, fontSize: "10px" }}>{h.file}:{h.line_start}{h.openable ? "" : " (excerpt)"}</div>
                  </button>
                ))
            ) : (
              groups.map((g) => (
                <div key={g.name} style={{ marginBottom: "10px" }}>
                  <div style={{ color: C.faint, fontSize: "10px", letterSpacing: "0.06em", textTransform: "uppercase", padding: "4px 8px" }}>{g.name} ({g.docs.length})</div>
                  {g.docs.map((d) => (
                    <button key={d.file} type="button" style={rowStyle(selected === d.file)} onClick={() => open(d.file)} title={d.file}>{d.title}</button>
                  ))}
                </div>
              ))
            )}
            {!hits && index.hidden > 0 && (
              <div style={{ color: C.faint, fontSize: "10px", padding: "6px 8px" }}>{index.hidden} empty or unfilled template files are not shown.</div>
            )}
          </div>
          </div>

          <div style={{ flex: 1, minWidth: 0, position: "relative" }}>
          <div style={{ position: "absolute", inset: 0, overflowY: "auto", paddingRight: "6px", lineHeight: 1.55, color: "#D5D9DF" }}>
            {docError ? <div style={{ color: "#F59E0B" }}>{docError}</div> :
              !selected ? (
                <div style={{ color: C.muted, paddingTop: "4px" }}>
                  <div style={{ fontSize: "13px", fontWeight: 500, color: C.text, marginBottom: "6px" }}>What RunShore has learned</div>
                  Every fix, incident and guide recorded while building and testing the platform: the same material Ask AI uses to explain what happened. Pick a document on the left, or search.
                </div>
              ) : !doc ? <div style={{ color: C.faint }}>Loading...</div> : (
                <div>
                  <div style={{ color: C.faint, fontSize: "10px", marginBottom: "8px" }}>
                    {doc.group} · {doc.file}{doc.modified ? ` · updated ${new Date(doc.modified).toLocaleDateString()}` : ""}{doc.truncated ? " · shortened (very long file)" : ""}
                  </div>
                  <Markdown text={doc.text} />
                </div>
              )}
          </div>
          </div>
        </div>
      )}
    </>
  );
}

// ---- the tab -------------------------------------------------------------------
export default function LearnTab() {
  const [view, setView] = useState(() => {
    try { return localStorage.getItem(VIEW_KEY) === "library" ? "library" : "lessons"; } catch { return "lessons"; }
  });
  const choose = (v) => {
    setView(v);
    try { localStorage.setItem(VIEW_KEY, v); } catch { /* per-browser convenience only */ }
  };
  return (
    <div style={{ fontFamily: SANS, fontSize: "11px", color: C.text, display: "flex", flexDirection: "column", gap: "8px", flex: 1, minHeight: 0 }}>
      <div style={{ display: "flex", gap: "6px", alignItems: "center" }} role="tablist" aria-label="Learn view">
        <button type="button" role="tab" aria-selected={view === "lessons"} style={smallBtn(view === "lessons")} onClick={() => choose("lessons")}>Lessons</button>
        <button type="button" role="tab" aria-selected={view === "library"} style={smallBtn(view === "library")} onClick={() => choose("library")}>Library</button>
        <span style={{ color: C.faint, fontSize: "10px", marginLeft: "6px" }}>
          {view === "lessons" ? "Structured lessons with Ask AI as your tutor" : "Fixes, incidents and guides recorded while building RunShore"}
        </span>
      </div>
      {view === "lessons" ? <LessonsView /> : <LibraryView />}
    </div>
  );
}
