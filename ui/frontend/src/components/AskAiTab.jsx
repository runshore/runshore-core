import React, { useEffect, useRef, useState } from "react";
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api
import { normalizeKnowledgeSources, sourceLabel } from "./knowledgeSources.js";
import { normalizeSearchStatus } from "./searchStatus.js";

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
// Which search is in use (keywords, or keywords + meaning): read-only, see ui/backend/ai/search_status.go.
const SEARCH_STATUS_URL = AI_URL.replace(/\/chat$/, "/search-status");
const SEARCH_STATUS_POLL_MS = 30000;
const LAST_CHAT_KEY = "dbplat.askai.lastChat";

const MONO =
  '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace';

// Safe Markdown renderer. All text is rendered as React text nodes;
// no HTML is injected and no third-party Markdown dependency is required.
function renderInline(text, keyPrefix = "inline") {
  const source = String(text ?? "");
  const tokenPattern =
    /(\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)|\*\*([^*]+)\*\*|__([^_]+)__|`([^`]+)`|\*([^*]+)\*|_([^_]+)_)/g;
  const nodes = [];
  let cursor = 0;
  let index = 0;

  for (const match of source.matchAll(tokenPattern)) {
    if (match.index > cursor) {
      nodes.push(
        <React.Fragment key={`${keyPrefix}-text-${index++}`}>
          {source.slice(cursor, match.index)}
        </React.Fragment>
      );
    }

    const key = `${keyPrefix}-token-${index++}`;
    if (match[2] !== undefined && match[3] !== undefined) {
      // Only http(s) links are clickable. Other URL schemes remain plain text.
      nodes.push(
        <a
          key={key}
          href={match[3]}
          target="_blank"
          rel="noopener noreferrer"
          style={{ color: "#B9D2EA", textDecoration: "underline", textUnderlineOffset: "2px" }}
        >
          {match[2]}
        </a>
      );
    } else if (match[4] !== undefined || match[5] !== undefined) {
      nodes.push(<strong key={key}>{match[4] ?? match[5]}</strong>);
    } else if (match[6] !== undefined) {
      nodes.push(
        <code
          key={key}
          style={{
            background: "#17212B",
            border: "1px solid #3B4B5B",
            borderRadius: "5px",
            padding: "1px 5px",
            color: "#B9D2EA",
            fontFamily: '"SF Mono","JetBrains Mono","Fira Code",Consolas,monospace',
            fontSize: "0.92em",
            overflowWrap: "anywhere",
          }}
        >
          {match[6]}
        </code>
      );
    } else {
      nodes.push(<em key={key}>{match[7] ?? match[8]}</em>);
    }
    cursor = match.index + match[0].length;
  }

  if (cursor < source.length) {
    nodes.push(
      <React.Fragment key={`${keyPrefix}-text-${index}`}>
        {source.slice(cursor)}
      </React.Fragment>
    );
  }

  return nodes;
}

function renderMarkdown(content) {
  const lines = String(content ?? "").replace(/\r\n?/g, "\n").split("\n");
  const blocks = [];
  let lineIndex = 0;
  let blockIndex = 0;

  const isSpecialLine = (line) =>
    /^\s*```/.test(line) ||
    /^#{1,6}\s+/.test(line) ||
    /^\s*([-*_])(?:\s*\1){2,}\s*$/.test(line) ||
    /^\s*[-*+]\s+/.test(line) ||
    /^\s*\d+[.)]\s+/.test(line) ||
    /^\s*>\s?/.test(line);

  while (lineIndex < lines.length) {
    const line = lines[lineIndex];

    if (!line.trim()) {
      lineIndex += 1;
      continue;
    }

    const blockKey = `markdown-${blockIndex++}`;
    const fence = line.match(/^\s*```([\w.+-]*)\s*$/);
    if (fence) {
      const language = fence[1] || "";
      lineIndex += 1;
      const codeLines = [];
      while (lineIndex < lines.length && !/^\s*```\s*$/.test(lines[lineIndex])) {
        codeLines.push(lines[lineIndex]);
        lineIndex += 1;
      }
      if (lineIndex < lines.length) lineIndex += 1;

      blocks.push(
        <div
          key={blockKey}
          style={{
            margin: "9px 0 15px",
            border: "1px solid #3D4B59",
            borderRadius: "9px",
            overflow: "hidden",
            background: "#151D26",
          }}
        >
          {language && (
            <div
              style={{
                padding: "6px 11px",
                borderBottom: "1px solid #34414D",
                color: "#AAB8C5",
                fontSize: "11px",
                fontWeight: 600,
                letterSpacing: "0.03em",
                textTransform: "uppercase",
              }}
            >
              {language}
            </div>
          )}
          <pre
            style={{
              margin: 0,
              padding: "12px 14px",
              overflowX: "auto",
              whiteSpace: "pre",
              color: "#DCE6EF",
              fontFamily: '"SF Mono","JetBrains Mono","Fira Code",Consolas,monospace',
              fontSize: "12px",
              lineHeight: 1.6,
              tabSize: 2,
            }}
          >
            <code>{codeLines.join("\n")}</code>
          </pre>
        </div>
      );
      continue;
    }

    const heading = line.match(/^(#{1,6})\s+(.+?)\s*#*\s*$/);
    if (heading) {
      const level = heading[1].length;
      const sizes = { 1: "21px", 2: "19px", 3: "17px", 4: "15px", 5: "14px", 6: "13px" };
      const HeadingTag = level <= 2 ? "h3" : "h4";
      blocks.push(
        <HeadingTag
          key={blockKey}
          style={{
            margin: level <= 2 ? "8px 0 11px" : "7px 0 9px",
            color: "#F0F3F6",
            fontSize: sizes[level],
            lineHeight: 1.35,
            fontWeight: 700,
            letterSpacing: "-0.01em",
          }}
        >
          {renderInline(heading[2], blockKey)}
        </HeadingTag>
      );
      lineIndex += 1;
      continue;
    }

    if (/^\s*([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
      blocks.push(
        <hr
          key={blockKey}
          style={{ border: 0, borderTop: "1px solid #465360", margin: "13px 0" }}
        />
      );
      lineIndex += 1;
      continue;
    }

    const listStart = line.match(/^(\s*)([-*+]|\d+[.)])\s+(.+)$/);
    if (listStart) {
      const indent = listStart[1].replace(/\t/g, "  ").length;
      const ordered = /^\d/.test(listStart[2]);
      const items = [];

      while (lineIndex < lines.length) {
        const itemMatch = lines[lineIndex].match(/^(\s*)([-*+]|\d+[.)])\s+(.+)$/);
        if (!itemMatch) break;
        const itemIndent = itemMatch[1].replace(/\t/g, "  ").length;
        const itemOrdered = /^\d/.test(itemMatch[2]);
        if (itemIndent !== indent || itemOrdered !== ordered) break;

        const itemText = [itemMatch[3]];
        lineIndex += 1;

        while (
          lineIndex < lines.length &&
          lines[lineIndex].trim() &&
          /^\s{2,}\S/.test(lines[lineIndex]) &&
          !/^\s{2,}([-*+]|\d+[.)])\s+/.test(lines[lineIndex])
        ) {
          itemText.push(lines[lineIndex].trim());
          lineIndex += 1;
        }
        items.push(itemText.join(" "));
      }

      const ListTag = ordered ? "ol" : "ul";
      blocks.push(
        <ListTag
          key={blockKey}
          style={{
            margin: "5px 0 14px",
            paddingLeft: "25px",
            color: "#E2E8EE",
            lineHeight: 1.65,
          }}
        >
          {items.map((item, itemIndex) => (
            <li key={`${blockKey}-item-${itemIndex}`} style={{ paddingLeft: "3px", margin: "3px 0" }}>
              {renderInline(item, `${blockKey}-item-${itemIndex}`)}
            </li>
          ))}
        </ListTag>
      );
      continue;
    }

    if (/^\s*>\s?/.test(line)) {
      const quoteLines = [];
      while (lineIndex < lines.length && /^\s*>\s?/.test(lines[lineIndex])) {
        quoteLines.push(lines[lineIndex].replace(/^\s*>\s?/, ""));
        lineIndex += 1;
      }
      blocks.push(
        <blockquote
          key={blockKey}
          style={{
            margin: "8px 0 14px",
            padding: "8px 13px",
            borderLeft: "3px solid #6686A3",
            borderRadius: "0 7px 7px 0",
            background: "#1B2732",
            color: "#C8D2DC",
          }}
        >
          {quoteLines.map((quoteLine, quoteIndex) => (
            <p key={`${blockKey}-quote-${quoteIndex}`} style={{ margin: "2px 0" }}>
              {renderInline(quoteLine, `${blockKey}-quote-${quoteIndex}`)}
            </p>
          ))}
        </blockquote>
      );
      continue;
    }

    const paragraphLines = [line.trim()];
    lineIndex += 1;
    while (
      lineIndex < lines.length &&
      lines[lineIndex].trim() &&
      !isSpecialLine(lines[lineIndex])
    ) {
      paragraphLines.push(lines[lineIndex].trim());
      lineIndex += 1;
    }
    const paragraphText = paragraphLines.join(" ");

    const sourceDeclaration = paragraphText.match(/^(Sources?|References?)\s*:\s*(.+)$/i);
    if (sourceDeclaration) {
      blocks.push(
        <div
          key={blockKey}
          style={{
            display: "flex",
            alignItems: "flex-start",
            gap: "10px",
            margin: "4px 0 15px",
            padding: "10px 12px",
            border: "1px solid #3D5367",
            borderLeft: "3px solid #7395B5",
            borderRadius: "8px",
            background: "#1A2733",
          }}
        >
          <span
            style={{
              flexShrink: 0,
              color: "#AFC7DD",
              fontSize: "10px",
              fontWeight: 750,
              letterSpacing: "0.07em",
              textTransform: "uppercase",
              paddingTop: "2px",
            }}
          >
            {sourceDeclaration[1]}
          </span>
          <span style={{ minWidth: 0, color: "#CFD9E2", fontSize: "13px", lineHeight: 1.55 }}>
            {renderInline(sourceDeclaration[2], `${blockKey}-source`)}
          </span>
        </div>
      );
    } else {
      blocks.push(
        <p
          key={blockKey}
          style={{
            margin: "0 0 13px",
            color: "inherit",
            lineHeight: 1.68,
            whiteSpace: "pre-wrap",
            overflowWrap: "anywhere",
          }}
        >
          {renderInline(paragraphText, blockKey)}
        </p>
      );
    }
  }

  return blocks;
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
  color: "#C6D0DA",
  border: "1px solid #46515E",
  borderRadius: "7px",
  padding: "6px 10px",
  fontFamily: 'var(--font-sans, system-ui, -apple-system, "Segoe UI", sans-serif)',
  fontSize: "12px",
  fontWeight: 500,
  cursor: "pointer",
  whiteSpace: "nowrap",
};

export default function AskAiTab({ domainScope, selectedDB, isOpen = true }) {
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
  const inputRef = useRef(null);
  const [searchStatus, setSearchStatus] = useState(null);

  useEffect(() => {
    if (isOpen) inputRef.current?.focus({ preventScroll: true });
  }, [isOpen]);

  // Show which search is in use. Polled gently while the tab is open; if the
  // request fails the line simply disappears.
  useEffect(() => {
    if (!isOpen) return undefined;
    let cancelled = false;
    const load = () =>
      fetch(SEARCH_STATUS_URL)
        .then((r) => (r.ok ? r.json() : null))
        .then((data) => {
          if (!cancelled) setSearchStatus(normalizeSearchStatus(data));
        })
        .catch(() => {
          if (!cancelled) setSearchStatus(null);
        });
    load();
    const timer = setInterval(load, SEARCH_STATUS_POLL_MS);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [isOpen]);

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
        body: JSON.stringify({ message: text, history, scope: domainScope, database: selectedDB }),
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
          knowledge: normalizeKnowledgeSources(data),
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
        fontFamily: 'var(--font-sans, system-ui, -apple-system, "Segoe UI", sans-serif)',
        fontSize: "14px",
        color: "#E3E7EC",
        display: "flex",
        flexDirection: "column",
        flex: "1 1 0",
        minHeight: 0,
        minWidth: 0,
        userSelect: "text",
        WebkitUserSelect: "text",
      }}
    >
      <div
        style={{
          color: "#AAB4BF",
          fontSize: "12px",
          lineHeight: 1.45,
          marginBottom: "12px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: "12px",
          flexShrink: 0,
        }}
      >
        <span>
          Read-only assistant: explains and diagnoses using live platform state
          ({domainScope} scope). It cannot change anything -- use the buttons for
          actions.
          {searchStatus && (
            <span
              data-testid="ask-ai-search-status"
              style={{ display: "block", marginTop: "4px", fontSize: "11px", color: searchStatus.tone === "good" ? "#8FC9A0" : "#C6B88E" }}
            >
              {searchStatus.text}
              {searchStatus.hint && <span style={{ color: "#A4AAB3" }}> {searchStatus.hint}</span>}
            </span>
          )}
        </span>
        {messages.length > 0 && (
          <button
            type="button"
            onClick={() => copy("all", conversationText())}
            style={{ ...SMALL_BUTTON, flexShrink: 0 }}
          >
            {copied === "all" ? "Copied" : "Copy Chat"}
          </button>
        )}
      </div>

      <div
        style={{
          flex: "1 1 0",
          minHeight: 0,
          minWidth: 0,
          overflowY: "auto",
          overscrollBehavior: "contain",
          display: "flex",
          flexDirection: "column",
          gap: "14px",
          padding: "4px 8px 12px 2px",
          scrollbarGutter: "stable",
        }}
      >
        {messages.length === 0 && (
          <div
            style={{
              margin: "auto",
              width: "min(100%, 620px)",
              padding: "24px 12px 30px",
              textAlign: "center",
              color: "#DDE3E9",
            }}
          >
            <div style={{ fontSize: "23px", fontWeight: 650, letterSpacing: "-0.025em" }}>
              What would you like to understand?
            </div>
            <p style={{ margin: "10px auto 22px", maxWidth: "500px", color: "#AAB4BF", fontSize: "14px", lineHeight: 1.6 }}>
              Ask about database health, backup and recovery, replication, Kubernetes or recent assessment results.
            </p>
            <div style={{ display: "flex", justifyContent: "center", flexWrap: "wrap", gap: "9px" }}>
              {[
                "Summarise the current platform health",
                "Check MySQL replication status",
                "Explain the latest backup result",
              ].map((prompt) => (
                <button
                  key={prompt}
                  type="button"
                  onClick={() => setInput(prompt)}
                  style={{
                    border: "1px solid #46515E",
                    borderRadius: "9px",
                    padding: "9px 12px",
                    background: "#252E38",
                    color: "#D7DEE6",
                    font: '500 12px var(--font-sans, system-ui, sans-serif)',
                    cursor: "pointer",
                    textAlign: "left",
                  }}
                >
                  {prompt}
                </button>
              ))}
            </div>
          </div>
        )}

        {messages.map((m, index) => (
          <div
            key={index}
            style={{
              alignSelf: m.role === "user" ? "flex-end" : "stretch",
              maxWidth: m.role === "user" ? "84%" : "100%",
              background: m.role === "user" ? "#2B3B4C" : "#242D37",
              border: `1px solid ${m.error ? "#945B5B" : "#3B4652"}`,
              borderRadius: "12px",
              padding: "13px 16px",
              color: m.error ? "#F0B4B4" : "#E8EDF2",
              whiteSpace: "pre-wrap",
              overflowWrap: "anywhere",
              fontFamily: 'var(--font-sans, system-ui, -apple-system, "Segoe UI", sans-serif)',
              fontSize: "14px",
              lineHeight: 1.65,
            }}
          >
            {m.role === "assistant" && !m.error ? renderMarkdown(m.content) : m.content}
            {m.role === "assistant" && (
              <div style={{ marginTop: "6px", textAlign: "right" }}>
                <button
                  type="button"
                  onClick={() => copy(index, m.content)}
                  style={{
                    ...SMALL_BUTTON,
                    padding: "4px 9px",
                    fontSize: "11px",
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
                      style={{ color: "#AFC7DF", textDecoration: "underline", textUnderlineOffset: "2px" }}
                    >
                      {c.title || c.url}
                    </a>
                  </span>
                ))}
              </div>
            )}
            {m.knowledge && m.knowledge.cited.length > 0 && (
              <div style={{ marginTop: "6px", color: "#A4AAB3", fontSize: "10px" }}>
                From the RunShore knowledge base:{" "}
                {m.knowledge.cited.map((s, i) => (
                  <span key={`${s.file}-${s.lineStart}-${i}`}>
                    {i > 0 && " \u00b7 "}
                    {sourceLabel(s)}
                  </span>
                ))}
              </div>
            )}
            {m.knowledge && m.knowledge.cited.length === 0 && m.knowledge.searched.length > 0 && (
              <div style={{ marginTop: "6px", color: "#A4AAB3", fontSize: "10px" }}>
                Searched the knowledge base; the answer names none of:{" "}
                {m.knowledge.searched.slice(0, 3).map((s, i) => (
                  <span key={`${s.file}-${s.lineStart}-${i}`}>
                    {i > 0 && " \u00b7 "}
                    {sourceLabel(s)}
                  </span>
                ))}
              </div>
            )}
            {m.knowledge && m.knowledge.weak && (
              <div style={{ marginTop: "6px", color: "#C6B88E", fontSize: "11px" }}>
                Weak match: the shipped RunShore documents may not cover this question.
              </div>
            )}
            {m.knowledge && m.knowledge.unverified.length > 0 && (
              <div style={{ marginTop: "6px", color: "#C6B88E", fontSize: "11px" }}>
                Check before relying on this: the answer names {m.knowledge.unverified.join(", ")}, which this search did not find.
              </div>
            )}
            {m.role === "assistant" &&
              !m.error &&
              m.toolCalls &&
              m.toolCalls.filter((c) => toolLabel(c) !== "web_search").length === 0 && (
                <div style={{ marginTop: "9px", color: "#C6B88E", fontSize: "11px" }}>
                  No live platform data was used for this answer.
                </div>
              )}
            {m.truncated && (
              <div style={{ marginTop: "9px", color: "#C6B88E", fontSize: "11px" }}>
                Answer may be incomplete because a tool limit was reached.
              </div>
            )}
          </div>
        ))}

        {loading && (
          <div
            role="status"
            style={{
              alignSelf: "flex-start",
              padding: "9px 12px",
              border: "1px solid #3B4652",
              borderRadius: "9px",
              background: "#242D37",
              color: "#C1CBD5",
              fontSize: "13px",
            }}
          >
            Checking live platform state…
          </div>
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
            border: "1px solid #3B4652",
            borderRadius: "10px",
            background: "#1B222B",
            padding: "10px 12px",
            marginBottom: "10px",
            maxHeight: "220px",
            overflowY: "auto",
            flexShrink: 0,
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

      <div
        style={{
          display: "flex",
          flexWrap: "wrap",
          gap: "10px",
          marginTop: "12px",
          paddingTop: "13px",
          borderTop: "1px solid #394450",
          alignItems: "stretch",
          flexShrink: 0,
        }}
      >
        <textarea
          ref={inputRef}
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
            flex: "1 1 420px",
            minWidth: "min(100%, 280px)",
            minHeight: "86px",
            maxHeight: "190px",
            boxSizing: "border-box",
            resize: "vertical",
            background: "#171E26",
            color: "#F0F3F6",
            border: "1px solid #4A5663",
            borderRadius: "10px",
            padding: "12px 14px",
            fontFamily: 'var(--font-sans, system-ui, -apple-system, "Segoe UI", sans-serif)',
            fontSize: "14px",
            lineHeight: 1.5,
            outlineOffset: "2px",
          }}
        />
        <button
          type="button"
          onClick={send}
          disabled={loading || !input.trim()}
          style={{
            alignSelf: "stretch",
            minWidth: "82px",
            background: loading || !input.trim() ? "#3A444F" : "#496782",
            color: "#F4F6F8",
            border: "1px solid #5C7892",
            borderRadius: "10px",
            padding: "0 18px",
            fontFamily: 'var(--font-sans, system-ui, -apple-system, "Segoe UI", sans-serif)',
            fontSize: "13px",
            fontWeight: 650,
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
        style={{
          color: validationError ? "#D99A9A" : "#8F9BA8",
          fontSize: "11px",
          lineHeight: 1.4,
          marginTop: "6px",
          flexShrink: 0,
        }}
      >
        {validationError || `${input.length.toLocaleString()} / ${MAX_MESSAGE_CHARS.toLocaleString()} characters`}
      </div>
    </div>
  );
}
