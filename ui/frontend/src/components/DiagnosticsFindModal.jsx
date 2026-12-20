import React, { useEffect, useMemo, useRef, useState } from "react";

function highlightLine(line, query, active) {
  if (!query) return line;

  const lowerLine = line.toLowerCase();
  const lowerQuery = query.toLowerCase();
  const parts = [];
  let cursor = 0;
  let matchIndex = lowerLine.indexOf(lowerQuery, cursor);
  let key = 0;

  while (matchIndex !== -1) {
    if (matchIndex > cursor) {
      parts.push(
        <React.Fragment key={`text-${key++}`}>
          {line.slice(cursor, matchIndex)}
        </React.Fragment>
      );
    }

    parts.push(
      <mark
        key={`match-${key++}`}
        style={{
          background: active ? "#B7791F" : "#66521F",
          color: "#FFF7D6",
          borderRadius: "2px",
          padding: "0 1px",
        }}
      >
        {line.slice(matchIndex, matchIndex + query.length)}
      </mark>
    );

    cursor = matchIndex + query.length;
    matchIndex = lowerLine.indexOf(lowerQuery, cursor);
  }

  if (cursor < line.length) {
    parts.push(
      <React.Fragment key={`text-${key}`}>
        {line.slice(cursor)}
      </React.Fragment>
    );
  }

  return parts;
}

function fallbackCopy(text) {
  const textarea = document.createElement("textarea");
  textarea.value = text;
  textarea.setAttribute("readonly", "");
  textarea.style.position = "fixed";
  textarea.style.opacity = "0";
  textarea.style.pointerEvents = "none";
  document.body.appendChild(textarea);
  textarea.select();
  const copied = document.execCommand("copy");
  document.body.removeChild(textarea);
  if (!copied) throw new Error("Clipboard access was denied by the browser.");
}

export default function DiagnosticsFindModal({
  output,
  database,
  scope,
  onClose,
}) {
  const [query, setQuery] = useState("");
  const [rawActiveIndex, setActiveIndex] = useState(0);
  const [copyStatus, setCopyStatus] = useState("");
  const inputRef = useRef(null);
  const activeResultRef = useRef(null);
  const outputRef = useRef(null);
  const copyStatusTimeoutRef = useRef(null);

  const fullOutput = String(output || "");
  const lines = useMemo(() => fullOutput.split(/\r?\n/), [fullOutput]);

  const matches = useMemo(() => {
    const term = query.trim().toLowerCase();
    if (!term) return [];

    return lines.reduce((items, line, index) => {
      if (line.toLowerCase().includes(term)) {
        items.push({ lineNumber: index + 1, line });
      }
      return items;
    }, []);
  }, [lines, query]);
  // the chosen match can never point past the end of the list (derived, not corrected in an effect)
  const activeIndex = Math.min(rawActiveIndex, Math.max(0, matches.length - 1));

  useEffect(() => {
    inputRef.current?.focus();
    return () => {
      if (copyStatusTimeoutRef.current) {
        window.clearTimeout(copyStatusTimeoutRef.current);
      }
    };
  }, []);

  useEffect(() => {
    activeResultRef.current?.scrollIntoView({ block: "nearest" });
  }, [activeIndex, matches.length]);

  const showCopyStatus = (message) => {
    setCopyStatus(message);
    if (copyStatusTimeoutRef.current) {
      window.clearTimeout(copyStatusTimeoutRef.current);
    }
    copyStatusTimeoutRef.current = window.setTimeout(() => {
      setCopyStatus("");
      copyStatusTimeoutRef.current = null;
    }, 3500);
  };

  const copyText = async (text, label) => {
    if (!String(text || "").trim()) {
      showCopyStatus("There is no text to copy.");
      return;
    }

    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
      } else {
        fallbackCopy(text);
      }
      showCopyStatus(`${label} copied. Paste it into Ask AI.`);
    } catch (error) {
      try {
        fallbackCopy(text);
        showCopyStatus(`${label} copied. Paste it into Ask AI.`);
      } catch (fallbackError) {
        showCopyStatus(
          `Copy failed: ${fallbackError?.message || error?.message || "clipboard unavailable"}`
        );
      }
    }
  };

  const handleCopySelection = () => {
    const selection = window.getSelection();
    const selectedText = selection?.toString() || "";
    const root = outputRef.current;
    const anchorInside = root && selection?.anchorNode && root.contains(selection.anchorNode);
    const focusInside = root && selection?.focusNode && root.contains(selection.focusNode);

    if (!selectedText.trim() || !anchorInside || !focusInside) {
      showCopyStatus("Select the text you need in the results below, then choose COPY SELECTED.");
      return;
    }

    void copyText(selectedText, "Selected diagnostics text");
  };

  const moveMatch = (direction) => {
    if (!matches.length) return;
    setActiveIndex((activeIndex + direction + matches.length) % matches.length);
  };

  const handleSearchKeyDown = (event) => {
    if (event.key === "Escape") {
      event.preventDefault();
      onClose();
    } else if (event.key === "Enter") {
      event.preventDefault();
      moveMatch(event.shiftKey ? -1 : 1);
    }
  };

  const buttonStyle = (disabled = false) => ({
    border: "1px solid #464E58",
    borderRadius: "4px",
    background: "#2A2F3A",
    color: disabled ? "#767E89" : "#E7EAED",
    padding: "7px 10px",
    fontSize: "10px",
    fontWeight: 500,
    letterSpacing: "0.035em",
    cursor: disabled ? "not-allowed" : "pointer",
    opacity: disabled ? 0.5 : 1,
    whiteSpace: "nowrap",
  });

  return (
    <div
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
      style={{
        position: "fixed",
        inset: 0,
        zIndex: 10000,
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        padding: "20px",
        background: "rgba(17, 21, 33, 0.78)",
      }}
    >
      <section
        role="dialog"
        aria-modal="true"
        aria-labelledby="diagnostics-find-title"
        style={{
          width: "min(1100px, 96vw)",
          height: "min(800px, 90vh)",
          display: "flex",
          flexDirection: "column",
          overflow: "hidden",
          background: "#212633",
          border: "1px solid #464E58",
          borderRadius: "7px",
          boxShadow: "0 24px 80px rgba(0,0,0,.5)",
          color: "#E7EAED",
        }}
      >
        <header
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: "12px",
            padding: "13px 16px",
            borderBottom: "1px solid #3A424D",
            background: "#2A2F3B",
          }}
        >
          <div style={{ minWidth: 0 }}>
            <h2
              id="diagnostics-find-title"
              style={{
                margin: 0,
                fontSize: "11px",
                fontWeight: 700,
                letterSpacing: "0.06em",
              }}
            >
              FIND AND COPY DIAGNOSTICS RESULTS
            </h2>
            <div style={{ marginTop: "4px", color: "#A4AAB3", fontSize: "10px" }}>
              {database || "DATABASE"} · {String(scope || "KUBERNETES").toUpperCase()} · READ ONLY
            </div>
          </div>
          <button type="button" onClick={onClose} style={buttonStyle()}>
            CLOSE
          </button>
        </header>

        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: "8px",
            flexWrap: "wrap",
            padding: "12px 16px",
            borderBottom: "1px solid #3A424D",
          }}
        >
          <input
            ref={inputRef}
            type="search"
            value={query}
            onChange={(event) => {
              setQuery(event.target.value);
              setActiveIndex(0);
            }}
            onKeyDown={handleSearchKeyDown}
            placeholder="Find text, e.g. Unhealthy, probe, timeout, BackOff..."
            aria-label="Search diagnostics results"
            style={{
              flex: "1 1 280px",
              minWidth: 0,
              boxSizing: "border-box",
              border: "1px solid #59616B",
              borderRadius: "4px",
              outline: "none",
              background: "#181C25",
              color: "#F9FAFB",
              padding: "9px 11px",
              fontSize: "11px",
            }}
          />
          <span
            aria-live="polite"
            style={{
              minWidth: "100px",
              color: "#D4D8DD",
              fontSize: "10px",
              textAlign: "right",
              fontVariantNumeric: "tabular-nums",
            }}
          >
            {query.trim()
              ? `${matches.length ? activeIndex + 1 : 0} of ${matches.length} matches`
              : "Enter search text"}
          </span>
          <button
            type="button"
            onClick={() => moveMatch(-1)}
            disabled={!matches.length}
            style={buttonStyle(!matches.length)}
            title="Previous match (Shift+Enter)"
          >
            PREVIOUS
          </button>
          <button
            type="button"
            onClick={() => moveMatch(1)}
            disabled={!matches.length}
            style={buttonStyle(!matches.length)}
            title="Next match (Enter)"
          >
            NEXT
          </button>
          <button
            type="button"
            onClick={() => void copyText(fullOutput, "All diagnostics")}
            disabled={!fullOutput.trim()}
            style={buttonStyle(!fullOutput.trim())}
            title="Copy the complete diagnostics output"
          >
            COPY ALL
          </button>
          <button
            type="button"
            onMouseDown={(event) => event.preventDefault()}
            onClick={handleCopySelection}
            style={{
              ...buttonStyle(),
              borderColor: "#347D63",
              background: "#17352D",
              color: "#D9F3E8",
            }}
            title="Copy only the text selected in the results below"
          >
            COPY SELECTED
          </button>
        </div>

        <div
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: "10px",
            flexWrap: "wrap",
            padding: "7px 16px",
            color: "#A4AAB3",
            fontSize: "10px",
            borderBottom: "1px solid #313742",
          }}
        >
          <span>Search highlights matches. Select any portion of the output and choose COPY SELECTED, or choose COPY ALL.</span>
          <span aria-live="polite" style={{ color: copyStatus.startsWith("Copy failed") ? "#FCA5A5" : "#86D6B2" }}>
            {copyStatus}
          </span>
        </div>

        <div
          ref={outputRef}
          role="region"
          aria-label="Selectable diagnostics output"
          tabIndex={0}
          style={{
            flex: 1,
            minHeight: 0,
            overflow: "auto",
            padding: "12px 16px",
            fontFamily: '"SFMono-Regular", Consolas, "Liberation Mono", monospace',
            fontSize: "10px",
            lineHeight: 1.6,
            userSelect: "text",
            cursor: "text",
          }}
        >
          {!fullOutput ? (
            <div style={{ color: "#A4AAB3", padding: "18px 8px" }}>
              No diagnostics output is available.
            </div>
          ) : (
            <pre style={{ margin: 0, color: "#E3E7EC", whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>
              {lines.map((line, index) => {
                const lineNumber = index + 1;
                const matchIndex = matches.findIndex((match) => match.lineNumber === lineNumber);
                const active = matchIndex !== -1 && matchIndex === activeIndex;
                return (
                  <React.Fragment key={lineNumber}>
                    {index > 0 ? "\n" : ""}
                    <span
                      ref={active ? activeResultRef : null}
                      data-line-number={lineNumber}
                      style={active ? { background: "rgba(79, 139, 201, .24)" } : undefined}
                    >
                      {highlightLine(line, query.trim(), active)}
                    </span>
                  </React.Fragment>
                );
              })}
            </pre>
          )}
        </div>
      </section>
    </div>
  );
}
