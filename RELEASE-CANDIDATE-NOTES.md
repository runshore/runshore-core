# RunShore V2 containerd distribution — release candidate

This package is assembled from the reconciled containerd source snapshot.
It excludes local backup snapshots, generated environment files containing
credentials, the developer's SAP response file, and SAP ASE installer media.

SAP ASE media and a customer-owned response file must be supplied separately.
This is a release candidate, not a production-certified installer: platform
installation paths and secret-free startup must pass the final acceptance
checks before general distribution.

## Consumer-package curation

This consumer archive omits developer-only repository inspection, migration,
commit/synchronisation and one-off patch tooling; historical duplicate
handover/design copies; internal UI patch payload snapshots; internal Docker
audit helpers; the developer's local image digest; and an environment-specific
S3 backup inventory. The integrated application source, customer installers,
platform operations, supported database workflows, tests and ordinary
administrative tooling are retained. The original development repositories
and source snapshot are not modified by this packaging step.

The consumer archive also excludes internal batch-verification runners and
engineering repository-sync/customer-environment handover notes. The actual
test suites remain under `tests/` and the platform/library test files remain
available in the source tree; the batch orchestration wrappers are not shipped.

## Revision 3 runtime-controller recovery

Revision 3 restores the two required tracked-source runtime controllers from
an archive exported directly from the Lima `work/containerd-runtime` checkout:

- `scripts/runtime/manage-stack.sh` — application start, stop, reset, status,
  and explicit full rebuild. It manages only the Go backend, Node proxy and
  Vite frontend; infrastructure lifecycle remains separate.
- `scripts/runtime/stop_inflight.sh` — clean-start and reset coordination for
  assessment, PITR, failover, replication and workload processes. Its
  containerd-edition branch handles Kubernetes-family scopes and does not
  remove or stop Docker/containerd runtimes.

Both scripts are included with executable mode. They were restored verbatim;
no logic was rewritten during packaging. The manager's read-only `status`
operation was exercised in the isolated candidate and reported all three
application processes offline, as expected in the package-validation
container. The nine shipped regression scripts pass, and all 746 shipped
shell scripts pass `bash -n`.

The following are deliberately not claimed as tested: application startup or
shutdown against a live host, workload/restore cleanup against a live cluster,
full Go/frontend build, native Linux installation, macOS/Lima installation,
or Windows PowerShell execution. Revision 3 remains a release candidate until
those host-level acceptance checks are completed.

## Revision 3 consumer curation

Revision 3 also removes Mac-to-private-laptop engineering utilities and
engineering runbook material that depended on a developer-specific WSL
username, laptop SSH alias or LAN address. Obsolete references to those
helpers were removed from the customer learning/reference text. The Windows
path parser test now uses a generic `Example User` fixture. No customer
installation, database workflow or supported platform entry point was removed.

The existing Ask AI `rag/index/knowledge-index.json` was not regenerated in
this packaging pass. Its refresh and removal of stale indexed engineering
material remain a separate acceptance item; until then, Ask AI may retrieve
some historical development terminology even though the corresponding
engineering files are not shipped.
