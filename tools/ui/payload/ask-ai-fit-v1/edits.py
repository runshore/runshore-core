#!/usr/bin/env python3
"""ask-ai-fit-v1: the Ask AI tab fits its panel; the conversation scrolls, the text box stays visible.
Usage: python3 edits.py <repo-root>. Each edit: skipped if applied, applied only if its anchor occurs once, else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []

def edit(rel, marker, old, new):
    p = root / rel; t = p.read_text()
    if marker in t:
        out.append(f"  SKIP  {rel}: already applied ({marker[:40]})"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
    t = t.replace(old, new); p.write_text(t); out.append(f"  OK    {rel}")

A = "ui/frontend/src/components/AskAiTab.jsx"
D = "ui/frontend/src/components/DiscoveryPanel.jsx"

# 1. The feed area becomes a column for Ask AI, with a floor of 320px, and does not scroll itself
edit(D, "runshore-ask-ai-fit-v1",
     ': styles.terminalStream}>',
     ': activeTab === "ASK AI" /* runshore-ask-ai-fit-v1: the chat scrolls inside; the text box stays visible */'
     ' ? { ...styles.terminalStream, display: "flex", flexDirection: "column", overflowY: "hidden", paddingBottom: 0, minHeight: "320px" }'
     ' : styles.terminalStream}>')

# 2. Ask AI fills that area instead of growing to its content
edit(A, 'flex: "1 1 0", // runshore-ask-ai-fit-v1',
     '        height: "100%",\n        minHeight: "360px",\n',
     '        flex: "1 1 0", // runshore-ask-ai-fit-v1: fill the feed area, never push the text box out\n        minHeight: 0,\n')

# 3. The conversation is the part that shrinks and scrolls
edit(A, "minHeight: 0, // runshore-ask-ai-fit-v1 conversation",
     '          flex: 1,\n          overflowY: "auto",\n          display: "flex",\n          flexDirection: "column",\n          gap: "10px",\n',
     '          flex: 1,\n          minHeight: 0, // runshore-ask-ai-fit-v1 conversation\n          overflowY: "auto",\n          display: "flex",\n          flexDirection: "column",\n          gap: "10px",\n')

# 4. Text box 5 -> 3 lines, leaving more room for answers
edit(A, "rows={3} /* runshore-ask-ai-fit-v1 */",
     '          rows={5}\n',
     '          rows={3} /* runshore-ask-ai-fit-v1 */\n')

print("\n".join(out)); print("EDITS=OK")
