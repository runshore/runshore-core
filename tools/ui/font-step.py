#!/usr/bin/env python3
"""runshore-font-step: change every font size in ui/frontend/src by STEP px (default -1).
Sizes at or below FLOOR (10px) are left alone so small labels stay readable.
Covers: JSX fontSize ("12px", '12px', 12, ternaries), LearnTab heading map, CSS font-size,
the CSS font shorthand, --text-* tokens and var(--text-*, Npx) fallbacks.
Usage: font-step.py <src dir> <backup dir> [step]   (prints every change; backs up each file first)"""
import re, sys, os, shutil
src, backup = sys.argv[1], sys.argv[2]
STEP = float(sys.argv[3]) if len(sys.argv) > 3 else -1.0
FLOOR = 10.0
def new(n):
    v = float(n)
    if v <= FLOOR: return n
    v = max(FLOOR, v + STEP)
    return str(int(v)) if v == int(v) else str(v)
PX = re.compile(r"(?<![\w.#-])(\d+(?:\.\d+)?)px")
def px(m): return new(m.group(1)) + "px"
def jsx(s):
    # fontSize: <expression up to , } or newline>
    def fs(m):
        expr = m.group(2)
        if re.fullmatch(r"\s*\d+(?:\.\d+)?\s*", expr):      # bare number = px in React
            return m.group(1) + re.sub(r"\d+(?:\.\d+)?", lambda k: new(k.group(0)), expr)
        return m.group(1) + PX.sub(px, expr)
    s = re.sub(r"(fontSize\s*:\s*)([^,}\n]+)", fs, s)
    s = re.sub(r"(const size = \{[^}]*\})", lambda m: PX.sub(px, m.group(1)), s)   # LearnTab headings
    s = re.sub(r"(var\(--text-[a-z]+,\s*)(\d+(?:\.\d+)?)px", lambda m: m.group(1) + new(m.group(2)) + "px", s)
    return s
def css(s):
    s = re.sub(r"(font-size\s*:\s*)(\d+(?:\.\d+)?)px", lambda m: m.group(1) + new(m.group(2)) + "px", s)
    s = re.sub(r"(\bfont\s*:\s*(?:\d{3}\s+)?)(\d+(?:\.\d+)?)px", lambda m: m.group(1) + new(m.group(2)) + "px", s)
    s = re.sub(r"(--text-[a-z0-9]+\s*:\s*)(\d+(?:\.\d+)?)px", lambda m: m.group(1) + new(m.group(2)) + "px", s)
    return s
total = 0
for root, _, files in os.walk(src):
    for f in files:
        p = os.path.join(root, f)
        if f.endswith((".jsx", ".js")): fn = jsx
        elif f.endswith(".css"): fn = css
        else: continue
        old = open(p).read(); out = fn(old)
        if out == old: continue
        a, b = old.splitlines(), out.splitlines()
        n = sum(1 for x, y in zip(a, b) if x != y)
        rel = os.path.relpath(p, src)
        os.makedirs(os.path.dirname(os.path.join(backup, rel)), exist_ok=True)
        shutil.copy2(p, os.path.join(backup, rel))
        open(p, "w").write(out); total += n
        print(f"  {rel}: {n} line(s) changed")
print(f"font-step {STEP:+g}px (floor {FLOOR:g}px): {total} line(s) changed; backups in {backup}")
