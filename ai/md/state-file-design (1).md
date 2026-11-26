# Single State File Per Entity — Design

## Problem this solves

This session found four independent copies of the MySQL root password across
the repo, two of which had drifted from the real, live value:

| File | Role | Was it correct? |
|---|---|---|
| `db-platform/mysql/shared/env/mysql.env` | container init value | ✅ (ground truth, confirmed via `docker inspect`) |
| `db-platform/mysql/assessment/assessment.env` | assessment validation | ❌ stale, fixed this session |
| `observability/pmm/registration/mysql/docker/runtime.env` | PMM registration | ❌ stale, fixed this session |
| `observability/pmm/advanced-analytics/mysql/runtime.env` | PMM advanced analytics | ❌ stale, fixed this session |

Postgres and MongoDB happened to still agree across their own copies — but
nothing structurally prevents them from drifting the same way the next time
someone edits one file and not the others. Terraform avoids this class of bug
by having exactly one state file per managed resource, written by the tool
that provisions it, with every other consumer reading from that file (or
`terraform output`) instead of keeping its own copy. This design applies the
same idea here.

## Core principle

**Only the script that deploys an entity is allowed to decide its
configuration. Everything else reads, never redefines.**

Today, `assessment.env` and both `runtime.env` files each independently
declare `MYSQL_PASSWORD`. Under this design, none of them would declare it —
they'd all read it from one file that `deploy.sh` itself writes.

## State file location and format

One file per platform, written by that platform's `deploy.sh`:

```
db-platform/<platform>/runtime/state.env
```

This slots into an existing convention rather than inventing a new one —
`mongodb/runtime/`, `postgres/runtime/`, `mysql/runtime/`, and
`sybase/runtime/` (which already has a hand-maintained `sybase.env`) all
already exist as directories in this repo.

**Format: plain `KEY=value`, shell-sourceable.** Not JSON. Every consumer
identified so far is a bash script that already does `source
"${SCRIPT_DIR}/runtime.env"` — matching that existing pattern means zero new
parsing logic in any shell script, just a change of *which* file gets
sourced. (The Go backend can still read this format with the small env-file
parser already written for the first version of the Connection Info
endpoint, if that endpoint later switches to reading state files instead of
`docker inspect` — see "Effect on Connection Info" below.)

## Schema (MySQL example)

```bash
# db-platform/mysql/runtime/state.env
# Written by deploy.sh on successful deploy. Do not hand-edit — this file
# is regenerated on every deploy and reflects exactly what was deployed,
# not what was intended.
MYSQL_CONTAINER=mysql-assessment
MYSQL_HOST=mysql-assessment
MYSQL_PORT=3306
MYSQL_USER=root
MYSQL_PASSWORD=REPLACEME!
MYSQL_DATABASE=assessmentdb
DEPLOYED_AT=2026-07-16T15:14:20Z
DEPLOYED_BY_SCRIPT=db-platform/mysql/deploy/docker/deploy.sh
```

Same shape for Postgres and MongoDB, using whatever fields their `deploy.sh`
already has in hand at deploy time (Mongo's would include
`MONGODB_AUTH_DB`, matching what `observability/pmm/registration/mongodb/docker/runtime.env`
already expects).

`DEPLOYED_AT` and `DEPLOYED_BY_SCRIPT` are included so a consumer (or a
person debugging) can immediately tell whether the file reflects a real,
current deploy or a stale leftover from a previous one — this is the piece
that keeps the file honest the way Terraform state's own resource IDs do.

## What "destroy" does to it

`destroy.sh` should not silently leave a stale `state.env` behind — that
would just relocate the drift problem rather than remove it (a consumer
trusting a state file for a container that no longer exists is the same
failure mode as trusting a stale `assessment.env`). Two options, either is
fine to decide at implementation time:

- **Delete it** on destroy — simplest, but loses the record of "what was
  last deployed here" for debugging.
- **Keep it, but write `DEPLOYED=false`** — preserves history, and lets a
  consumer check that flag before trusting the rest of the file.

Either way, this is a *separate concern* from liveness. Whether the
container is actually running right now is what `docker inspect
<platform>-assessment` already answers (via `lifecycle.Discover()` in the
Go backend). The state file answers "what values would this deployment use
if it's running" — not "is it running." Don't conflate the two; a script
should check both when it matters (e.g. before authenticating).

## Migration path (non-breaking)

Every consumer switches from declaring its own copy to sourcing the state
file, with a fallback to its old local value if the state file doesn't
exist yet — so platforms can be migrated one at a time without breaking the
ones not yet touched:

```bash
STATE_FILE="${REPO_ROOT}/db-platform/mysql/runtime/state.env"
if [[ -f "${STATE_FILE}" ]]; then
    source "${STATE_FILE}"
else
    MYSQL_PASSWORD="${MYSQL_PASSWORD:-mysql}"   # old local fallback
fi
```

Once every consumer for a platform has been switched over and confirmed
working, the fallback line and the old duplicate declaration get deleted —
that's the actual fix landing, not just a new option being added.

## Known files that need migrating (confirmed this session, not exhaustive)

- `db-platform/mysql/assessment/assessment.env`
- `observability/pmm/registration/mysql/docker/runtime.env`
- `observability/pmm/advanced-analytics/mysql/runtime.env`
- `db-platform/mysql/deploy/docker/runtime.env` (exists per repo tree, not
  yet checked this session — likely a 4th/5th copy, needs the same
  grep-and-compare treatment before assuming it's fine)

Equivalent files likely exist for Postgres and MongoDB following the same
naming pattern (`deploy/docker/runtime.env`, `assessment/assessment.env`,
`observability/pmm/registration/<platform>/docker/runtime.env`,
`observability/pmm/advanced-analytics/<platform>/runtime.env`) — Postgres
and MongoDB happened to check out consistent this session, but that was
verified for *registration* and *advanced-analytics* only. **A full
`grep -rn` for password-like variable names across the whole repo should be
step 1 of implementation, not assumed complete from this design doc.**

## Effect on the Connection Info endpoint (built earlier this session)

Currently `/api/v1/connection-info` reads live values via `docker inspect`,
which works for MySQL and Postgres (real env vars set at container start)
but returned nothing for MongoDB — because MongoDB's admin user is created
*after* startup via a JS script, never exposed as a container env var. A
`state.env` written by `deploy.sh` at the moment it knows the real value
would fix this gap uniformly: MongoDB's password would finally be visible
in Connection Info, and all three platforms would be read the same way
instead of MySQL/Postgres using `docker inspect` while Mongo needs a
different mechanism. This isn't required for the state-file design itself
to work, but it's a natural follow-on once state files exist — worth doing
as a separate, later change rather than folding into this one.

## What this design deliberately does not do

- Does not touch Sybase — discontinued, not modeled on.
- Does not attempt cloud/Kubernetes state right now — same reasoning as the
  earlier `terraform show -json` decision: no live Multi-Cloud deploy
  exists yet to generate a meaningful state file from.
- Does not change how `deploy.sh` decides values in the first place (static
  from `shared/env/*.env` vs. generated) — that's an orthogonal decision.
  This design only fixes *propagation* of whatever value deploy.sh ends up
  using, to everything downstream.
