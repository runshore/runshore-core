# RunShore progress and status

Last updated 30 December 2026. Status words: COMPLETE (proven by evidence), IN PROGRESS, BLOCKED, NOT STARTED,
NEEDS VERIFICATION, NOT RUN. Code being present is not the same as working. Evidence detail is in
`docs/engineering/VALIDATION_EVIDENCE.md`.

## What RunShore is

A database assessment, observability and platform-engineering product. It deploys PostgreSQL, MySQL and MongoDB on
Kubernetes, registers them with PMM, New Relic and Splunk, runs recovery assessments, and includes an Ask AI helper.
This repository, `runshore-core`, is the single source of truth.

## Status by area

| Area | Status | Evidence |
|---|---|---|
| Clean Ubuntu 24.04 install with `setup.sh` and `validate` | COMPLETE | Clean-host run: validate passed, 0 failures, 0 warnings |
| PostgreSQL deploy through the UI (three instances healthy) | COMPLETE | Clean-host run |
| PostgreSQL logins and recovery (point-in-time) assessment | COMPLETE | Clean-host run, assessment succeeded |
| MySQL deploy and assessment | NOT RUN | Not repeated on the clean host |
| MongoDB deploy and assessment | NOT RUN | Not repeated on the clean host |
| PMM, New Relic, Splunk deploy | NOT RUN | Scripts exist |
| Registration of each database with each tool | NOT RUN | Scripts and API exist |
| AWS, Azure, GCP scopes | NOT RUN | No cloud account used |
| Ask AI on the clean host | NOT RUN | |
| Windows laptop (WSL) | IN PROGRESS | Code updated and prerequisite check passed; full validate not yet run there |
| Release package, install test, shellcheck | NOT RUN | Needs a release tarball; shellcheck not installed |
| Security hardening | IN PROGRESS | Register in `docs/engineering/SECURITY_REMEDIATION_REGISTER.md` |

## Platform decisions in force

- Containers run through containerd and k3s. Docker is not a Linux runtime dependency.
- One script per database or tool; `SCOPE` chooses the cluster. All four scopes behave the same.
- Sybase, SQL Server and CloudWatch are removed from `main`. They remain on branches `feature/sybase` and
  `feature/sql-server-kubernetes` and on a tag; none of those were tested again.
- Local material and cloud material are kept separate.

## Open items

- NEEDS VERIFICATION: which PostgreSQL manifest raises the `barmanObjectStore` deprecation warning.
- NEEDS VERIFICATION: destroy for MongoDB in the UI (`ValidDestroyActions` omits it).
- NEEDS VERIFICATION: `platform/capabilities/databases/*.yaml` and `db-platform/*/metadata.yaml` name paths that no
  longer exist. Not on the deploy path.
- Several documents and the first release tag are not finished (see `docs/engineering/REFACTORING_PROGRESS.md`).
- Empty placeholder documents remain held out of Ask AI: architecture, AWS deployment guide, platform rebuild runbook.

## Where to read next

- Deploying: `docs/deployment-guides/`
- Registration: `docs/registration/README.md`
- Extending: `docs/extending/adding-a-database.md` and `docs/extending/adding-an-observability-tool.md`
- Customer setup: `docs/CLIENT_SETUP.md`
