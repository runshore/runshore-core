# Database Assessment Platform — AI Context

Read this first if you're an AI assistant helping with this repo — either
via Claude Code running directly in this checkout, or via a log/error
pasted into a chat conversation. This file exists so you don't have to
rediscover the architecture from scratch every session.

## What this is

A self-service platform for deploying, observing, and disaster-recovery
testing production-grade databases (PostgreSQL, MySQL/PXC, MongoDB, Sybase
ASE) across six deployment targets: Docker, local VM (Lima), local
Kubernetes, AWS (EKS), Azure (AKS), GCP (GKE).

## The one thing that matters most: SCOPE

Every deploy/destroy/validate action in this repo is driven by a single
env var:

    SCOPE=vm db-platform/postgres/deploy/kubernetes/deploy.sh

`SCOPE` is read inside the deploy script itself, which branches only on
the narrow things that genuinely differ per environment (StorageClass
name, IAM/backup credentials). There is one script per database/tool —
not one per cloud. If you're asked to add cloud support for something,
the answer is almost never "write a new script" — it's "make the existing
script read $SCOPE correctly."

## Directory map

- `db-platform/<database>/deploy/{docker,kubernetes}/` — deploy/destroy/
  validate scripts per database.
- `observability/<tool>/` — Splunk, New Relic, PMM integrations. Each has
  its own `deploy/configure.sh` (or similar) with a canonical lifecycle:
  `prerequisites -> discover -> secret -> configure -> reconcile -> validate`.
- `observability/<tool>/registration/kubernetes/<database>/` — thin
  wrapper scripts (`register.sh`/`unregister.sh`/`validate.sh`) that the
  UI backend actually calls. These wrappers MUST forward arguments
  correctly to the real scripts they call — a wrapper silently swallowing
  an argument (calling the real script with `all` hardcoded, or with no
  argument at all) has been a real, repeated bug class in this repo.
- `platform/cloud/{aws,azure,gcp}/` — real Terraform for cloud Kubernetes
  clusters (EKS/AKS/GKE). Provisioning is a separate, manual step from
  the UI — the UI only ever points `kubectl` at whatever cluster is
  already up.
- `ui/backend/routes/` — Go backend. `platform_kubernetes.go`'s
  `withScopeEnv()` is the single dispatch point mentioned above.

## Real gotchas learned the hard way (read before debugging similar issues)

1. **Splunk's admin password AND HEC token regenerate on every real
   reinstall** (not pod/VM restarts, which preserve them) — the secret
   NAME itself can change too. Never hardcode a Splunk secret name;
   discover it from the running pod/namespace instead.

2. **`kubectl patch --type=merge` and `kubectl apply -f` don't mix.**
   If a script uses `patch` to change a resource, a later `apply -f
   <backup>` on the same resource may not clear fields the patch added —
   `apply` relies on the `last-applied-configuration` annotation for
   diffing, which `patch` never touches. To reliably clear a field added
   by `patch`, undo it with another `patch` that sets the field to
   `null` (JSON Merge Patch semantics: null = delete), not with `apply`.

3. **Never hardcode a StatefulSet pod's ordinal (e.g. `-rs0-0`,
   `-pxc-0`) as "the" pod to exec into.** Percona operators do rolling,
   one-pod-at-a-time restarts routinely; whichever ordinal you hardcode
   will eventually be `Terminating` right when your script runs. Always
   query for whichever pod in the set is actually `Running`.

4. **Clearing a Kubernetes CR's spec does not retroactively change an
   already-running sidecar process.** The pod has to actually restart to
   pick up the change. A script that patches a CR and immediately
   declares success (without waiting for the resulting rollout) will
   report "done" while the old behavior is still live for a while —
   this looks like a delivery/config bug but isn't.

5. **Any unguarded `curl`/`kubectl exec` inside a `$(...)` command
   substitution, under `set -Eeuo pipefail`, can silently kill the whole
   script on failure** — with zero error output, since the failure
   happens before any of the script's own error-handling code runs. Add
   `|| true` and check the result explicitly instead of trusting bash to
   surface the failure for you. If a script appears to "hang" or "die
   with no message," this is the first thing to suspect — confirm with:

       bash -x script.sh > trace.txt 2>&1; echo "exit: $?"; tail -40 trace.txt

   The last `+`-prefixed line in the trace is the exact command that
   killed it.

6. **Prefer complete file replacements over patches when giving fixes.**
   This repo has been hand-edited enough times that small copy/paste
   mistakes (a partial function copied into the wrong file, an old
   download applied instead of the newest one) have caused real,
   confusing regressions more than once. When fixing a script, always
   verify the fix actually landed in the live file before trusting a
   test result:

       grep -n "<distinctive string from the fix>" <path-to-live-file>

## Cross-engine migration reference (for future migration-assist work)

`db-platform/common/assessments/customer-order-assessment/` has parallel
`schema.sql`/`seed.sql`/`validation.sql` files for MySQL, MongoDB,
Postgres, and Sybase — the same logical dataset expressed in each
engine's dialect. This is the reference material for any future
"help migrate a customer's schema from X to Y" assistant feature; it is
not itself a migration tool.

## When helping with a failed setup.sh run

The person will likely paste `PLATFORM_SETUP_LOG.txt`. Read it for:
- `[MISSING]` lines that never got a matching `[OK]` after — installation
  was attempted and failed; the real error is usually a few lines above.
- Homebrew errors are usually permission issues (`/opt/homebrew`
  ownership) or a stale `brew` cache — `brew doctor` surfaces these.
- If Lima/Docker/Colima fail specifically, check whether virtualization
  is enabled and whether another hypervisor (Docker Desktop, UTM) is
  already holding the same resources.
