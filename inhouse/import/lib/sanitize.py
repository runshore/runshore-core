#!/usr/bin/env python3
"""inhouse/import/lib/sanitize.py (runshore-inhouse-import): removes a customer dump's privileged
statements before RunShore loads it. Usage: sanitize.py mysql|postgresql <in> <out>
Reads plain SQL (optionally gzip). Writes the kept statements to <out>. Prints one line per removed
statement kind ("REMOVED <n> <kind>") and "DATABASES <n>" (USE / \\connect targets seen). Exit 2 when
the file is not a plain SQL dump. Nothing here runs SQL."""
import gzip, re, sys

MYSQL_DENY = [
    ("grant/revoke", r"(GRANT|REVOKE)\b"),
    ("user/role", r"(CREATE|ALTER|DROP|RENAME)\s+(USER|ROLE)\b|SET\s+(PASSWORD|DEFAULT\s+ROLE|ROLE)\b"),
    ("server setting", r"SET\s+(GLOBAL|PERSIST|PERSIST_ONLY|@@GLOBAL)\b"),
    ("plugin/component", r"(INSTALL|UNINSTALL)\s+(PLUGIN|COMPONENT)\b"),
    ("file access", r"LOAD\s+(DATA|XML)\b|SELECT\b.*\bINTO\s+(OUT|DUMP)FILE\b"),
    ("replication/admin", r"(CHANGE\s+(MASTER|REPLICATION)|START\s+(SLAVE|REPLICA)|STOP\s+(SLAVE|REPLICA)|RESET\s+(MASTER|SLAVE|REPLICA)|PURGE\s+BINARY|SHUTDOWN|KILL|FLUSH\s+PRIVILEGES)\b"),
    ("database create/drop/use", r"(CREATE|DROP)\s+(DATABASE|SCHEMA)\b|USE\b"),
    ("client command", r"(\\!|SYSTEM\b|SOURCE\b|\\\.)"),
]
PG_DENY = [
    ("grant/revoke", r"(GRANT|REVOKE)\b"),
    ("user/role", r"(CREATE|ALTER|DROP)\s+(ROLE|USER|GROUP)\b|SET\s+(ROLE|SESSION\s+AUTHORIZATION)\b|RESET\s+(ROLE|SESSION)"),
    ("ownership", r"ALTER\s+.*\bOWNER\s+TO\b"),
    ("server setting", r"ALTER\s+SYSTEM\b|ALTER\s+DATABASE\b|LOAD\b"),
    ("database create/drop", r"(CREATE|DROP)\s+DATABASE\b"),
    ("language", r"CREATE\s+(OR\s+REPLACE\s+)?(TRUSTED\s+)?(PROCEDURAL\s+)?LANGUAGE\b"),
    ("file/program access", r"COPY\b.*\b(PROGRAM\b|FROM\s+'|TO\s+')|\bpg_read_(binary_)?file\b|\blo_(import|export)\b"),
    ("client command", r"\\(!|connect|c\b|copy|o\b|i\b|ir\b|set\b|cd\b|setenv)"),
]
PG_EXTENSIONS_OK = {"plpgsql", "pg_trgm", "uuid-ossp", "pgcrypto", "hstore", "citext", "unaccent", "btree_gin", "btree_gist", "fuzzystrmatch", "intarray", "ltree", "tablefunc", "pg_stat_statements"}
DEFINER = re.compile(r"\s*DEFINER\s*=\s*(`[^`]*`|'[^']*'|\"[^\"]*\"|[^\s@]+)\s*@\s*(`[^`]*`|'[^']*'|\"[^\"]*\"|[^\s*/]+)", re.I)
LEAD = re.compile(r"^(\s|/\*!\d*|\*/|--[^\n]*\n)*", re.S)

def opener(p):
    with open(p, "rb") as f:
        head = f.read(4)
    if head.startswith(b"\x1f\x8b"):
        return gzip.open(p, "rt", encoding="utf-8", errors="replace")
    if head.startswith(b"PGDM"):
        sys.exit(2)
    return open(p, "r", encoding="utf-8", errors="replace")

def main():
    engine, src, dst = sys.argv[1:4]
    deny = [(k, re.compile(r"^\s*(" + v + r")", re.I | re.S)) for k, v in (MYSQL_DENY if engine == "mysql" else PG_DENY)]
    removed, dbs = {}, set()
    out = open(dst, "w", encoding="utf-8")
    buf, in_copy, seen_sql = [], False, False
    with opener(src) as f:
        for line in f:
            if in_copy:                       # PostgreSQL COPY ... FROM stdin data: passed through verbatim
                out.write(line)
                if line.rstrip("\r\n") == "\\.":
                    in_copy = False
                continue
            stripped = line.strip()
            if not buf and (stripped == "" or stripped.startswith("--")):
                out.write(line)
                continue
            if engine == "postgresql" and not buf and stripped.startswith("\\"):   # psql meta-command line
                m = re.match(r"\\(connect|c)\s+(\S+)", stripped)
                if m:
                    dbs.add(m.group(2))
                removed["client command"] = removed.get("client command", 0) + 1
                continue
            buf.append(line)
            if not stripped.endswith(";"):
                continue
            stmt = "".join(buf); buf = []
            body = LEAD.sub("", stmt)
            seen_sql = True
            if engine == "mysql":
                m = re.match(r"^\s*USE\s+`?([^`;\s]+)", body, re.I)
                if m:
                    dbs.add(m.group(1))
            kind = next((k for k, rx in deny if rx.match(body)), None)
            if engine == "postgresql" and kind is None:
                m = re.match(r"^\s*CREATE\s+EXTENSION\s+(IF\s+NOT\s+EXISTS\s+)?\"?([\w-]+)", body, re.I)
                if m and m.group(2).lower() not in PG_EXTENSIONS_OK:
                    kind = "extension"
            if kind:
                removed[kind] = removed.get(kind, 0) + 1
                continue
            if engine == "mysql" and "DEFINER" in stmt.upper():
                n = len(DEFINER.findall(stmt))
                if n:
                    stmt = DEFINER.sub("", stmt)
                    removed["definer clause"] = removed.get("definer clause", 0) + n
            out.write(stmt)
            if engine == "postgresql" and re.match(r"^\s*COPY\b.*\bFROM\s+stdin\b", body, re.I | re.S):
                in_copy = True
        if buf:
            out.write("".join(buf))
    out.close()
    if not seen_sql:
        sys.exit(2)
    for k, n in sorted(removed.items()):
        print(f"REMOVED {n} {k}")
    print(f"DATABASES {len(dbs)}")

if __name__ == "__main__":
    main()
