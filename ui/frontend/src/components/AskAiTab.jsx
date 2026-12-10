import React, { useEffect, useRef, useState } from "react";
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

// ASK AI -- chat with the read-only platform assistant
// (POST /api/v1/ai/chat). Answers are grounded in live platform state via
// read-only tools; each answer lists the tools it used. The assistant can
// explain and diagnose but cannot change anything -- actions stay on buttons.

const AI_URL = `${BACKEND_ORIGIN}/api/v1/ai/chat`;
const REQUEST_TIMEOUT_MS = 120000;
const HISTORY_TURNS = 20;
const MAX_MESSAGE_CHARS = 100000;
// Saved chats (GET/PUT/DELETE /api/v1/ai/chats) -- stored by the backend
// outside the repository, with disk limits (oldest deleted first).
const CHATS_URL = AI_URL.replace(/\/chat$/, "/chats");
const LAST_CHAT_KEY = "dbplat.askai.lastChat";

const MONO =
  '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace';

// Minimal, safe Markdown: **bold** and `code` only (rendered as React
// elements -- no HTML injection, no extra dependency).
function renderInline(text) {
  const parts = String(text).split(/(\*\*[^*]+\*\*|`[^`]+`)/g);
  return parts.map((part, i) => {
    if (part.startsWith("**") && part.endsWith("**") && part.length > 4) {
      return <strong key={i}>{part.slice(2, -2)}</strong>;
    }
    if (part.startsWith("`") && part.endsWith("`") && part.length > 2) {
      return (
        <code
          key={i}
          style={{ background: "#313742", borderRadius: "3px", padding: "0 4px", color: "#93C5FD" }}
        >
          {part.slice(1, -1)}
        </code>
      );
    }
    return <React.Fragment key={i}>{part}</React.Fragment>;
  });
}

async function copyText(text) {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    // Fallback for browsers that block the async clipboard API.
    const area = document.createElement("textarea");
    area.value = text;
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand("copy");
    document.body.removeChild(area);
    return ok;
  }
}

function toolLabel(call) {
  if (!call) return "";
  if (typeof call === "string") return call;
  return call.tool || call.name || "tool";
}

function newChatId() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
}

function rememberChat(id) {
  try {
    if (id) localStorage.setItem(LAST_CHAT_KEY, id);
    else localStorage.removeItem(LAST_CHAT_KEY);
  } catch {
    // storage blocked: the chat is still saved, it just won't reopen itself
  }
}

function lastChatId() {
  try {
    return localStorage.getItem(LAST_CHAT_KEY) || "";
  } catch {
    return "";
  }
}

function chatDate(value) {
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return "";
  return d.toLocaleString(undefined, {
    day: "numeric",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
  });
}

function megabytes(bytes) {
  const n = Number(bytes || 0);
  if (n < 1048576) return `${Math.max(1, Math.round(n / 1024))} KB`;
  return `${(n / 1048576).toFixed(1)} MB`;
}

const SMALL_BUTTON = {
  background: "transparent",
  color: "#3B82F6",
  border: "1px solid #313742",
  borderRadius: "4px",
  padding: "2px 8px",
  fontFamily: MONO,
  fontSize: "10px",
  cursor: "pointer",
  whiteSpace: "nowrap",
};

export default function AskAiTab({ domainScope }) {
  const [messages, setMessages] = useState([]);
  const [input, setInput] = useState("");
  const [loading, setLoading] = useState(false);
  const [copied, setCopied] = useState(null);
  const endRef = useRef(null);
  const [chatId, setChatId] = useState(() => newChatId());
  const [chatList, setChatList] = useState(null);
  const [showChats, setShowChats] = useState(false);
  const [historyNote, setHistoryNote] = useState("");
  const [validationError, setValidationError] = useState("");
  const unsaved = useRef(false);

  // Reopen the last chat when the tab is opened again (tab switch, reload,
  // restart).
  useEffect(() => {
    const id = lastChatId();
    if (!id) return undefined;
    let cancelled = false;
    fetch(`${CHATS_URL}/${encodeURIComponent(id)}`)
      .then((r) => (r.ok ? r.json() : null))
      .then((data) => {
        if (cancelled) return;
        if (!data || !Array.isArray(data.messages)) {
          rememberChat("");
          return;
        }
        setChatId(id);
        setMessages(data.messages);
        setTimeout(() => endRef.current?.scrollIntoView(), 50);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, []);

  // Save the chat after each completed answer.
  useEffect(() => {
    if (loading || !unsaved.current || messages.length === 0) return;
    unsaved.current = false;
    fetch(`${CHATS_URL}/${encodeURIComponent(chatId)}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ scope: domainScope, messages }),
    })
      .then(async (r) => {
        const data = await r.json().catch(() => ({}));
        if (!r.ok) throw new Error(data.error || `HTTP ${r.status}`);
        rememberChat(chatId);
        setHistoryNote(
          data.pruned > 0
            ? `Saved. ${data.pruned} oldest chat(s) deleted to stay within the disk limit.`
            : ""
        );
      })
      .catch((error) => setHistoryNote(`This chat was not saved: ${error?.message || error}`));
  }, [loading, messages, chatId, domainScope]);

  const loadChats = async () => {
    try {
      const r = await fetch(CHATS_URL);
      const data = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error(data.error || `HTTP ${r.status}`);
      setChatList(data);
    } catch (error) {
      setChatList(null);
      setHistoryNote(`Saved chats unavailable: ${error?.message || error}`);
    }
  };

  const toggleChats = () => {
    if (!showChats) loadChats();
    setShowChats(!showChats);
  };

  const openChat = async (id) => {
    if (loading) return;
    try {
      const r = await fetch(`${CHATS_URL}/${encodeURIComponent(id)}`);
      const data = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error(data.error || `HTTP ${r.status}`);
      setChatId(id);
      setMessages(Array.isArray(data.messages) ? data.messages : []);
      rememberChat(id);
      setShowChats(false);
      setHistoryNote("");
      setTimeout(() => endRef.current?.scrollIntoView(), 50);
    } catch (error) {
      setHistoryNote(`Could not open that chat: ${error?.message || error}`);
    }
  };

  const newChat = () => {
    if (loading) return;
    setChatId(newChatId());
    setMessages([]);
    rememberChat("");
    setShowChats(false);
    setHistoryNote("");
  };

  const deleteChat = async (id) => {
    if (!window.confirm("Delete this saved chat?")) return;
    try {
      const r = await fetch(`${CHATS_URL}/${encodeURIComponent(id)}`, { method: "DELETE" });
      if (!r.ok) {
        const data = await r.json().catch(() => ({}));
        throw new Error(data.error || `HTTP ${r.status}`);
      }
      if (id === chatId) newChat();
      loadChats();
    } catch (error) {
      setHistoryNote(`Could not delete: ${error?.message || error}`);
    }
  };

  const copy = async (key, text) => {
    if (await copyText(text)) {
      setCopied(key);
      setTimeout(() => setCopied(null), 1500);
    }
  };

  const conversationText = () =>
    messages
      .map((m) => `${m.role === "user" ? "You" : "AI"}: ${m.content}`)
      .join("\n\n");

  const scrollToEnd = () =>
    setTimeout(() => endRef.current?.scrollIntoView({ behavior: "smooth" }), 50);

  const send = async () => {
    if (!input.trim() || loading) return;
    if (input.length > MAX_MESSAGE_CHARS) {
      setValidationError(`Message is ${input.length.toLocaleString()} characters; Ask AI accepts up to ${MAX_MESSAGE_CHARS.toLocaleString()}.`);
      return;
    }
    const text = input;
    setValidationError("");

    const history = messages
      .filter((m) => !m.error)
      .slice(-HISTORY_TURNS)
      .map((m) => ({ role: m.role, content: m.content }));

    unsaved.current = true;
    setMessages((prev) => [...prev, { role: "user", content: text }]);
    setInput("");
    setLoading(true);
    scrollToEnd();

    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);

    try {
      const response = await fetch(AI_URL, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ message: text, history, scope: domainScope }),
        signal: controller.signal,
      });
      const data = await response.json().catch(() => ({}));

      if (!response.ok) {
        const reason = data.error || `HTTP ${response.status}`;
        // runshore-setup-checklist-v1: name the setting that is really missing or wrong.
        const hint =
          response.status === 503
            ? (/ANTHROPIC_MODEL/.test(reason)
                ? " -- set the model in ADMIN (Anthropic Model, for example claude-sonnet-5-5). No restart needed."
                : " -- add your Anthropic API key in ADMIN (Anthropic API Key). No restart needed.")
            : response.status === 502 && /not_found_error/.test(reason) && /model/i.test(reason)
              ? " -- the model name is not available to your key: check Anthropic Model in ADMIN."
              : response.status === 502 && /authentication_error|invalid x-api-key/i.test(reason)
                ? " -- the API key was refused: check Anthropic API Key in ADMIN."
                : "";
        setMessages((prev) => [
          ...prev,
          { role: "assistant", content: `${reason}${hint}`, error: true },
        ]);
        return;
      }

      setMessages((prev) => [
        ...prev,
        {
          role: "assistant",
          content: data.reply || "(no answer)",
          toolCalls: Array.isArray(data.tool_calls) ? data.tool_calls : [],
          citations: Array.isArray(data.citations)
            ? data.citations.filter((c) => c && /^https?:\/\//.test(String(c.url || "")))
            : [],
          truncated: Boolean(data.truncated),
        },
      ]);
    } catch (error) {
      const message =
        error?.name === "AbortError"
          ? "No answer within 2 minutes -- try a narrower question."
          : `Could not reach the AI assistant: ${error?.message || error}`;
      setMessages((prev) => [
        ...prev,
        { role: "assistant", content: message, error: true },
      ]);
    } finally {
      clearTimeout(timeoutId);
      setLoading(false);
      scrollToEnd();
    }
  };

  const onKeyDown = (event) => {
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault();
      send();
    }
  };

  return (
    <div
      style={{
        fontFamily: MONO,
        fontSize: "11px",
        display: "flex",
        flexDirection: "column",
        flex: "1 1 0", // runshore-ask-ai-fit-v1: fill the feed area, never push the text box out
        minHeight: 0,
        userSelect: "text",
        WebkitUserSelect: "text",
      }}
    >
      <div
        style={{
          color: "#A4AAB3",
          fontSize: "10px",
          marginBottom: "8px",
          display: "flex",
          justifyContent: "space-between",
          gap: "10px",
        }}
      >
        <span>
          Read-only assistant: explains and diagnoses using live platform state
          ({domainScope} scope). It cannot change anything -- use the buttons for
          actions.
        </span>
        {messages.length > 0 && (
          <button
            type="button"
            onClick={() => copy("all", conversationText())}
            style={{
              background: "transparent",
              color: "#3B82F6",
              border: "1px solid #313742",
              borderRadius: "4px",
              padding: "2px 8px",
              fontFamily: MONO,
              fontSize: "10px",
              cursor: "pointer",
              whiteSpace: "nowrap",
              alignSelf: "flex-start",
            }}
          >
            {copied === "all" ? "Copied" : "Copy Chat"}
          </button>
        )}
      </div>

      <div
        style={{
          flex: 1,
          minHeight: 0, // runshore-ask-ai-fit-v1 conversation
          overflowY: "auto",
          display: "flex",
          flexDirection: "column",
          gap: "10px",
          paddingRight: "4px",
        }}
      >
        {messages.length === 0 && (
          <div style={{ color: "#68707C" }}>
            Try: &quot;Is MySQL healthy?&quot; &middot; &quot;Is PMM registration
            working?&quot; &middot; &quot;What did the last assessment show?&quot;
          </div>
        )}

        {messages.map((m, index) => (
          <div
            key={index}
            style={{
              alignSelf: m.role === "user" ? "flex-end" : "stretch",
              maxWidth: m.role === "user" ? "80%" : "100%",
              background: m.role === "user" ? "#313742" : "#1C1F27",
              border: `1px solid ${m.error ? "#EF4444" : "#313742"}`,
              borderRadius: "6px",
              padding: "8px 10px",
              color: m.error ? "#EF4444" : "#F9FAFB",
              whiteSpace: "pre-wrap",
              lineHeight: 1.5,
            }}
          >
            {m.role === "assistant" && !m.error ? renderInline(m.content) : m.content}
            {m.role === "assistant" && (
              <div style={{ marginTop: "6px", textAlign: "right" }}>
                <button
                  type="button"
                  onClick={() => copy(index, m.content)}
                  style={{
                    background: "transparent",
                    color: "#3B82F6",
                    border: "1px solid #313742",
                    borderRadius: "4px",
                    padding: "2px 8px",
                    fontFamily: MONO,
                    fontSize: "10px",
                    cursor: "pointer",
                  }}
                >
                  {copied === index ? "Copied" : "Copy"}
                </button>
              </div>
            )}
            {m.toolCalls && m.toolCalls.length > 0 && (
              <div style={{ marginTop: "6px", color: "#A4AAB3", fontSize: "10px" }}>
                Sources: {m.toolCalls.map(toolLabel).join(", ")}
              </div>
            )}
            {m.citations && m.citations.length > 0 && (
              <div style={{ marginTop: "6px", color: "#A4AAB3", fontSize: "10px" }}>
                From the web:{" "}
                {m.citations.map((c, i) => (
                  <span key={c.url}>
                    {i > 0 && " \u00b7 "}
                    <a
                      href={c.url}
                      target="_blank"
                      rel="noopener noreferrer"
                      style={{ color: "#3B82F6" }}
                    >
                      {c.title || c.url}
                    </a>
                  </span>
                ))}
              </div>
            )}
            {m.role === "assistant" &&
              !m.error &&
              m.toolCalls &&
              m.toolCalls.filter((c) => toolLabel(c) !== "web_search").length === 0 && (
                <div style={{ marginTop: "6px", color: "#F59E0B", fontSize: "10px" }}>
                  No live platform data used for this answer.
                </div>
              )}
            {m.truncated && (
              <div style={{ marginTop: "6px", color: "#F59E0B", fontSize: "10px" }}>
                Answer may be incomplete (tool limit reached).
              </div>
            )}
          </div>
        ))}

        {loading && (
          <div style={{ color: "#A4AAB3" }}>Checking live platform state...</div>
        )}
        <div ref={endRef} />
      </div>

      {historyNote && (
        <div style={{ color: "#F59E0B", fontSize: "10px", marginBottom: "6px" }}>
          {historyNote}
        </div>
      )}

      {showChats && (
        <div
          style={{
            border: "1px solid #313742",
            borderRadius: "6px",
            background: "#1C1F27",
            padding: "6px 8px",
            marginBottom: "8px",
            maxHeight: "200px",
            overflowY: "auto",
          }}
        >
          {chatList && (
            <div style={{ color: "#68707C", fontSize: "10px", marginBottom: "4px" }}>
              {chatList.chats.length} of {chatList.max_chats} chats &middot;{" "}
              {megabytes(chatList.bytes_used)} of {megabytes(chatList.max_bytes)} &middot; oldest
              deleted first when full
            </div>
          )}
          {chatList && chatList.chats.length === 0 && (
            <div style={{ color: "#68707C" }}>No saved chats yet.</div>
          )}
          {chatList &&
            chatList.chats.map((c) => (
              <div
                key={c.id}
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: "8px",
                  padding: "3px 0",
                  borderTop: "1px solid #222731",
                }}
              >
                <button
                  type="button"
                  onClick={() => openChat(c.id)}
                  disabled={loading}
                  title={c.title}
                  style={{
                    flex: 1,
                    textAlign: "left",
                    background: "transparent",
                    border: "none",
                    padding: 0,
                    color: c.id === chatId ? "#93C5FD" : "#F9FAFB",
                    fontFamily: MONO,
                    fontSize: "10px",
                    cursor: "pointer",
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                  }}
                >
                  {c.title || "Untitled chat"}
                </button>
                <span style={{ color: "#68707C", fontSize: "10px", whiteSpace: "nowrap" }}>
                  {chatDate(c.updated)}
                  {c.scope ? ` \u00b7 ${c.scope}` : ""}
                </span>
                <button type="button" onClick={() => deleteChat(c.id)} style={SMALL_BUTTON}>
                  DELETE
                </button>
              </div>
            ))}
        </div>
      )}

      <div style={{ display: "flex", gap: "8px", marginTop: "10px" }}>
        <textarea
          value={input}
          onChange={(event) => {
            const value = event.target.value;
            setInput(value);
            setValidationError(value.length > MAX_MESSAGE_CHARS
              ? `Message is ${value.length.toLocaleString()} characters; Ask AI accepts up to ${MAX_MESSAGE_CHARS.toLocaleString()}.`
              : "");
          }}
          onKeyDown={onKeyDown}
          placeholder="Ask about the platform or paste diagnostic logs (Enter to send, Shift+Enter for a new line)"
          rows={3} /* runshore-ask-ai-fit-v1 */
          disabled={loading}
          style={{
            flex: 1,
            resize: "none",
            background: "#1C1F27",
            color: "#F9FAFB",
            border: "1px solid #484E56",
            borderRadius: "4px",
            padding: "8px",
            fontFamily: MONO,
            fontSize: "11px",
          }}
        />
        <button
          type="button"
          onClick={send}
          disabled={loading || !input.trim()}
          style={{
            background: loading || !input.trim() ? "#313742" : "#2563EB",
            color: "#F9FAFB",
            border: "none",
            borderRadius: "4px",
            padding: "0 16px",
            fontFamily: MONO,
            fontSize: "10px",
            fontWeight: 700,
            cursor: loading || !input.trim() ? "default" : "pointer",
          }}
        >
          {loading ? "..." : "Send"}
        </button>
        {/* chat-controls: next to SEND so they are always where you type */}
        <div style={{ display: "flex", flexDirection: "column", gap: "4px" }}>
          <button
            type="button"
            onClick={newChat}
            disabled={loading}
            title="Clear the screen and start a new chat (this one stays in Saved Chats)"
            style={SMALL_BUTTON}
          >
            Clear
          </button>
          <button type="button" onClick={toggleChats} style={SMALL_BUTTON}>
            {showChats ? "Hide Chats" : "Saved Chats"}
          </button>
        </div>
      </div>
      <div
        aria-live="polite"
        style={{ color: validationError ? "#EF4444" : "#A4AAB3", fontSize: "10px", marginTop: "4px" }}
      >
        {validationError || `${input.length.toLocaleString()} / ${MAX_MESSAGE_CHARS.toLocaleString()} characters`}
      </div>
    </div>
  );
}
