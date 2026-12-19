# Evidence and Ask AI (2 Nov 2026)

## What Ask AI can read
Ask AI is read-only. It cannot run shell, SQL or kubectl, or change anything.
It has evidence tools (code: ui/backend/ai/evidence.go):
- list_evidence(filter, database, scope): rescans every registered folder on each call and
  returns files newest first, at most 200, up to 3 folders deep.
  The filter matches FILE AND FOLDER NAMES ONLY, not the text inside files.
- read_evidence(source_id, path, offset): reads one text file in 24,000-character chunks
  (next_offset continues). Files over 4 MiB are refused. Content is scrubbed of secrets first.
It also has separate live-state and repository-reading tools (observed: it read
docs/troubleshooting.md and tools/ on 2 Nov).

## The registry (design, installed 2 Nov)
shared/config/evidence_sources.json lists the folders (42 sources). Each source links to the
databases and scopes it covers, so one folder can serve several databases.
Files stay where they are (no copies). A file's time is its own modification time - never the
time it was discovered or read.

## Safety rules
- Only approved folders can be registered: runtime/evidence, runtime/results,
  runtime/logs/{platform,newrelic,pmm,splunk,<database>}, runtime/{assessments,failover,replication}/<database>,
  db-platform/<database>/runtime/{evidence,logs}, db-platform/sybase/runtime/assessment/evidence,
  docs/reference, logs (backend/gateway/UI service logs), runtime/executions (one log per UI
  action - what ACTIVITY shows), shared/logs/<database|scope|platform>,
  platform/cloud/<cloud>/<cluster>/runtime/logs. A new kind of folder needs one code line and a rebuild.
- Paths must be inside the repository; symlinks pointing outside are refused.
- Readable types: .txt .log .md .json .jsonl .csv .yaml .yml .xml .out .history.
  Word, PDF and images are skipped - convert to text or Markdown.
- Files whose names contain secret, password, token, credential, private-key or kubeconfig,
  and .env files and secure.sh, are never listed or read.
- Ask AI cannot register folders itself.

## Reference documents
docs/reference holds guides, design documents and these notes (category "reference").
They say how things should work; evidence folders say what happened. Keep them apart.
Adding a file there needs no rebuild or restart.

## How to get a wide search
- Leave out database and scope to cover every registered folder.
- Say "search all the evidence and reference documents" so Ask AI actually looks.
- Name a document, date or run id to reach files older than the newest 200.
