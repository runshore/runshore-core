# RunShore 2 — handover and INHOUSE design (kept in the repo)

Updated 2026-12-01. Lives in `docs/` so it survives chat deletion and ASK AI (search_runbooks) can search it.
Full design document (Claude doc): https://claude.ai/artifact/4J9TtFBkRYCvzPc6Nbh7Dn

## Stack

- Repo `~/runshore-v2` on the Mac. React/Vite UI on localhost:5173, Go backend :8080 (Go 1.26, builds only on
  the Mac), Node proxy :9999, minikube on the Docker driver.
- Restart everything: `scripts/runtime/manage-stack.sh full`.
- Workspaces: CUSTOMER (the customer's own databases, read-only), INHOUSE (RunShore-owned copies restored from
  customer dumps), DEMO. Backend routes check `?workspace=`; `inhouseWorkspaceRefused` refuses other workspaces.
- Scopes: Kubernetes (local minikube), AWS, Azure, GCP. A change to one cloud scope applies to all.
- Engines: MySQL, PostgreSQL, MongoDB, SAP ASE (Sybase). A change applies to all four unless exempt.

## Working method (mandatory)

- Inspect before changing; report proposed file changes first. One installer per change, delivered to
  `tools/ui/runshore-v2-<name>.sh` with payload `tools/ui/payload/<name>/`.
- Installer pattern: SHA check of every target, backup, gofmt on changed Go files, go vet, go test, npm build,
  restore every file on any failure, then ask before `manage-stack.sh full`.
- Prompts say: "(Type y and Enter. Do not paste other commands while this waits.)". Scripts show each command,
  copy their output to the clipboard (pbcopy), and never print secrets.
- Never touch secure.sh. Never stop the user's own services (httpd on 8000). Ask before touching the laptop.
- No git commit/push/pull until the user approves the final interface. No database or service changes without
  explicit approval.
- Consistency, idempotency, simplicity. Every action starts from a clean environment.
- Every action in every panel reports to the Activity Discovery feed (running, then result and full log).
  Panel text sizes match the middle panel (10–11px).

## INHOUSE model (v3)

- Server first: a customer's database server is created at a chosen engine and version, then dumps are imported
  into it. One server per customer, engine and version; customers never share a server.
- Clean cluster: while a customer is measured, only that customer's databases run (performance report is clean).
- Plan before Provision: size from the dump/manifest, check the Inhouse cluster's disk, memory and copies running,
  and advise. RunShore advises only — it never grows storage, resizes minikube or moves to a cloud. Advice: move
  to a cloud scope (ADMIN: Inhouse cluster) or have local engineers add storage.
- Sizing: volume GiB = ceil((MB × (1 + headroom%) + engine base MB) / 1024). Engine base MB: mysql 1024,
  postgresql 512, mongodb 1024, sybase 2048. Memory limits: mysql 1Gi, postgresql 512Mi, mongodb 1Gi, sybase 2Gi.
  Fits = capacity OK and free disk ≥ volume × (1 + headroom). Cloud scopes: WARN only.
- ADMIN settings (shared/secrets/runtime/secrets.env, names only): INHOUSE_KUBE_CONTEXT, INHOUSE_MAX_RUNNING (2),
  INHOUSE_SPARE_GIB (2), INHOUSE_AUTOSTOP_MINUTES (120), INHOUSE_HEADROOM_PERCENT (30, 0..90).
- Kubernetes: namespace `inhouse`; labels runshore.io/owner=inhouse, kind=server, server=<id>, database=<id>;
  StatefulSet + Service + PVC + Secret `<resource>-creds`. Server id = customer-engine-version (dots → dashes),
  resource = `inh-<id>`.
- ASE: local only. Dumps use the PITR backup.sh pattern (`dump database ... with init` via Backup Server).
  `load database` needs a target at least as large as the source with the same layout (headeronly sizing: v3b).

## Code map

- Backend: `ui/backend/routes/inhouse_servers.go` (GET/POST /api/v1/inhouse/servers, ?plan=1 dry run,
  /:id/stop, /:id/start, DELETE /:id, GET /:id/log), `inhouse_plan.go`, `inhouse_cluster.go` (capacity, node
  stats, auto-stop, orphans), `inhouse_imports.go`.
- Adapters: `inhouse/server/lib/srv.sh`, `inhouse/server/<engine>/server.sh`, `inhouse/import/...`.
  Contract: CHECK PASS|WARN|FAIL lines, RESULT=OK|FAIL, RECORD lines.
- Records: `runtime/inhouse/servers/<id>/server.json` + `server.log`; a dropped server's log is kept in
  `runtime/inhouse/servers-dropped/<id>.log`.
- Frontend: `ui/frontend/src/components/inhouse/InhouseServersPanel.jsx` (right column of Inhouse > Databases),
  `components/observe/CustomerDatabasesPanel.jsx`, `components/shared/layout.js` (TWO_COLUMNS).
- Tools: `tools/inhouse/runshore-v2-inhouse-import-smoke.sh`, `runshore-v2-inhouse-capacity.sh`,
  `runshore-v2-laptop-dump-sybase.sh`.

## Status (2026-12-01)

- Installed: inhouse-import-v2, inhouse-list-filter-v1, inhouse-v3a (servers), inhouse-v3a1 (Activity feed for
  server actions, smaller fonts, server log endpoint, this file).
- Smoke passes MySQL, PostgreSQL, MongoDB imports (v2). ASE import not yet tested.
- First real ASE dump: logs/customer-dumps/20261201-013912/spring/runshore_app.dmp (runshore_app, source 700 MB:
  500 MB data + 200 MB log).

## Next

1. v3b: import into a server — target server choice, plan per import, one database per dump, ASE headeronly
   sizing, MongoDB nsFrom/nsTo, MySQL monitor line, first FAIL line in the Info note, manifests with source sizes.
2. v3c: clean-cluster rule ("Stop the others", Inhouse servers only; DEMO databases listed), readings labelled clean.
3. Workspace consistency: Run Diagnostics in all workspaces; DEMO's left column items for Customer and Inhouse.
4. Step 2: dumps of WordPress (MySQL), Django (PostgreSQL), IDURAR (MongoDB); later schema.sql + CSV import
   (JSON for MongoDB only; no XML).
5. ASK AI parity: enable web search (AI_WEB_SEARCH) by default from ADMIN, keep this handover current, add image
   search (needs a provider; the Anthropic API has web search and fetch, not image search).
6. Backlog: G6 toolUsers gap; remove tools/ui/payload/inhouse-v3a.tgz and logs/transfer/fix3a.tgz before any commit.
