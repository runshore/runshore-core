#!/usr/bin/env python3
# Built-in stand-in for GNU envsubst (gettext), so clients need not install it.
# Same rules: replaces $VAR and ${VAR} with the environment value (empty if unset);
# with an argument (e.g. '$A ${B}'), only the variables named in it are replaced.
import os, re, sys
pat = re.compile(r'\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))')
args = [a for a in sys.argv[1:] if not a.startswith('-')]
only = None
if args:
    only = {m.group(1) or m.group(2) for m in pat.finditer(' '.join(args))}
def rep(m):
    name = m.group(1) or m.group(2)
    if only is not None and name not in only:
        return m.group(0)
    return os.environ.get(name, '')
data = sys.stdin.buffer.read().decode('utf-8', 'surrogateescape')
sys.stdout.buffer.write(pat.sub(rep, data).encode('utf-8', 'surrogateescape'))
