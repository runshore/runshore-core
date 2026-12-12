#!/usr/bin/env python3
"""RunShore UI font: Helvetica Neue, lighter weights, sizes unchanged. Idempotent.
Usage: runshore-ui-font-transform.py <ui/frontend dir>"""
import os, re, sys
root = os.path.join(sys.argv[1], "src")
SANS = '"Helvetica Neue", Helvetica, Arial, sans-serif'
MONO = 'Menlo, "SF Mono", Consolas, "DejaVu Sans Mono", monospace'
rules = [
    (re.compile(r'--font-sans(\s*):(\s*)[^;!}]+'), lambda m: f'--font-sans{m.group(1)}:{m.group(2)}{SANS}'),
    (re.compile(r'--font-monospace(\s*):(\s*)[^;!}]+'), lambda m: f'--font-monospace{m.group(1)}:{m.group(2)}{MONO}'),
    (re.compile(r'var\(--font-sans,\s*Inter,system-ui,sans-serif\)'), lambda m: f'var(--font-sans,{SANS})'),
    (re.compile(r"""fontFamily(\s*):(\s*)(['"])system-ui[^'"]*\3"""), lambda m: f'fontFamily{m.group(1)}:{m.group(2)}"var(--font-sans)"'),
    (re.compile(r"""(fontWeight\s*:\s*)(['"]?)600\2(?!\d)"""), lambda m: f'{m.group(1)}{m.group(2)}500{m.group(2)}'),
    (re.compile(r'(font-weight\s*:\s*)600(?!\d)'), lambda m: f'{m.group(1)}500'),
]
total = 0
for d, _, files in os.walk(root):
    if "node_modules" in d: continue
    for f in files:
        if not f.endswith((".css", ".jsx", ".js", ".tsx", ".ts")): continue
        p = os.path.join(d, f); s = open(p, encoding="utf-8").read(); n = 0
        for rx, fn in rules:
            s, k = rx.subn(fn, s); n += k
        if n:
            new = s
            if new != open(p, encoding="utf-8").read():
                open(p, "w", encoding="utf-8").write(new)
                print(f"  changed {os.path.relpath(p, sys.argv[1])}: {n} edit(s)"); total += 1
print(f"  files changed: {total}")
