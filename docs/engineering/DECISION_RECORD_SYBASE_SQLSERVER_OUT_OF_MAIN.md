# Decision record: Sybase and SQL Server are not part of main

Status: accepted, implemented 23-24 December 2026.

## Decision

RunShore main supports three databases: MySQL, PostgreSQL and MongoDB.
SAP ASE (Sybase) and Microsoft SQL Server are not part of main. CloudWatch is also removed.
The aim is a smaller, simpler and consistent product. Sybase and SQL Server can still be provided to a customer who needs them.

## Why

- Simplicity and consistency: every platform change should apply to all clouds and all databases. Two extra engines with their own images, installers, licensed media and telemetry gaps made that rule costly to keep.
- Sybase needed customer-supplied SAP media and an image that RunShore could not ship.
- The RAG and refactoring work is the current focus.

This is the stated exemption to the "one rule for all databases" principle.

## Where the work is kept (the audit trail)

| What | Where |
|---|---|
| Last commit with Sybase and CloudWatch | branch `feature/sybase` and annotated tag `pre-sybase-cloudwatch-removal` (commit `708c8132`) |
| SQL Server work | branch `feature/sql-server-kubernetes` (commit `714477e7`) |
| CloudWatch removal | commit `dcef839a` |
| Sybase removal | commits `9516a8f0`, `1cd577b3`, `44663b20`, `a801d091`, `6a289080`, `111902eb`, `aa4bf24f`, `96b85e6c`, `e2af422d`, `0bfd1466`, `4ca0fb66` |

To see what was removed: `git diff pre-sybase-cloudwatch-removal HEAD`.
To work on Sybase again: `git checkout feature/sybase`.

## What was removed from main

Backend and frontend Sybase support, the Sybase platform and client app, the orchestrator, installer and uninstaller steps (including the SAP media offer), workload and report scripts, and the Sybase parts of the New Relic, PMM and Splunk integrations and dashboards. The installer group `sybase` became `podman`.

## What was kept on purpose

- `docs/` and `knowledge/`, including the Sybase pages. They are history and part of the audit trail. When a page conflicts with this record, this record is current.
- `tools/`, which is outside this change. Some tests there (`sap_media_*`, `sybase_prereqs`) no longer have anything to test.
- Tests that check an engine RunShore does not offer is refused.

## Open items

- Podman is needed by the MySQL and MongoDB workload builds but is not installed by default.
- The retrieval corpus and eval cases still mention Sybase; they were not changed.
