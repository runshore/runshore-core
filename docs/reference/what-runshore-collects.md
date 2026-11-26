# What RunShore collects from a customer database (MySQL)

For the customer's DBA and security team. Applies to **Customer Integration**, MySQL, in the
"RunShore connects to the database" direction. PostgreSQL and MongoDB will follow the same rules.
Last updated: 26 Nov 2026.

## Where RunShore runs

RunShore is installed **inside the customer's own network, one installation per customer**.
Nothing is sent to RunShore Ltd or to any other customer. All data below stays on that installation.

## Connections RunShore makes

| From | To | Why |
|---|---|---|
| RunShore (its Kubernetes cluster) | the database host and port the customer gives | Test, Discover, Activity, Assess |
| PMM (inside the same RunShore installation) | the same database | continuous monitoring after Register |

RunShore never opens a connection from the database side, never logs in to the database host's
operating system, and never installs anything on the database host in this direction.

## The account RunShore uses

A dedicated account, for example `runshore_monitor`, with:

| Privilege | Why | What it allows |
|---|---|---|
| SELECT | read the catalogue, performance_schema, and settings | reading tables the grant covers (scope the grant to limit this) |
| PROCESS | see running statements and InnoDB status | seeing other sessions' statements |
| REPLICATION CLIENT | read replication status | replication status only |
| RELOAD | PMM's collector uses FLUSH commands | FLUSH commands; **cannot read or change table data, but is not strictly read-only** |

At **Test connection**, RunShore refuses an account that holds any data-changing or admin right
(INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, SUPER, FILE, GRANT OPTION, ALL, and similar).
RunShore never runs a statement that changes data, schema, users or settings.

## What RunShore reads

**Discover** (system catalogues only, no table rows):
- server version, uptime and selected settings (buffer pool, connections, character set,
  binary log and its retention, durability settings, redo log size, TLS settings);
- per schema and the 50 largest tables: name, engine, row estimate, data and index size,
  number of indexes, whether a primary key exists;
- accounts: user name, host, locked yes/no, SUPER yes/no, GRANT OPTION yes/no, password set yes/no.
  **Password hashes are never read or stored.** This needs SELECT on `mysql.user`; without it the
  account checks are skipped and the report says so.

**Activity** (performance_schema):
- the top application statements as **digests**: the statement shape with every value replaced by
  `?` (for example `SELECT ... WHERE option_name = ?`), with counts, timings and rows read/returned.
  RunShore's own and PMM's statements are filtered out;
- server status counters read twice, 5 seconds apart (load, connections, temporary tables, redo);
- wait-event totals, current lock waits, replication status.

**Assess** uses only the Discover and Activity readings above.

**Monitor** asks PMM only; it does not touch the database.

## What PMM keeps

PMM collects MySQL metrics and Query Analytics through the same account. RunShore registers each
customer database with **query examples switched off** (`--disable-queryexamples`), so Query Analytics
keeps statement shapes and timings, not real values. If the installed PMM version cannot switch them
off, Register shows a warning. PMM keeps its data for its configured retention period (30 days by default).

## What RunShore never collects

- table rows or any business data;
- real values from statements (digests only; PMM query examples off);
- password hashes;
- operating-system files, logs or metrics from the database host (not visible in this direction; the
  report lists host CPU and memory as "not verifiable").

## Where it is stored, and for how long

On the RunShore installation, readable only by the RunShore service user (folders 700, files 600):

| What | Where | Kept |
|---|---|---|
| connection details (host, port, account name) | `shared/runtime/observe/customer-databases.json` | until the database is removed |
| the account's password | `shared/secrets/runtime/observe/<name>.env` (base64-encoded, **not encrypted**; protected by file permissions only) | until the database is removed |
| latest Discover, Activity and Assessment | `shared/runtime/observe/{discover,activity,assess}/<name>.json` | until replaced or removed |
| downloaded reports | wherever the user saves them | customer's choice |

Passwords are never shown in the screen, the API, logs or reports.

## How to disconnect

1. In RunShore: **Connect → Unregister** (removes the database from PMM), then **Remove**
   (removes the connection details, the password file and saved readings).
2. In MySQL: `DROP USER 'runshore_monitor'@'<host>';`

## Known limits (honest list)

- The password file is encoded, not encrypted. Encryption at rest is planned.
- RunShore checks the account's rights, but it cannot stop a customer granting more later;
  Test connection re-checks each time it is run.
- The connection to the database uses TLS when the server offers it; RunShore does not yet refuse
  an unencrypted connection.
