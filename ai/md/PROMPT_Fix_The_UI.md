# Prompt: Verify and finish fixing the UI

You're picking up a React + Go platform-orchestration UI. The frontend went through a full, verified migration this session (monolithic `App.jsx` → `services/`/`hooks/`/`components/`), and it now genuinely works end-to-end — confirmed by a real, successful Kubernetes Postgres deployment triggered through the UI. But one real backend gap was found and fixed *without* being build-verified yet, and a full manual smoke-test was interrupted partway through. Your job is to close both out.

## Ground rules from this session — keep following them

- **Never guess.** Read the actual current file content before touching anything — this repo has repeatedly drifted from what was last known (files silently grow, get rewritten, or never land on the user's machine after being "shipped").
- **File downloads to the user's machine fail silently and often.** When a `grep -c` check on their machine doesn't match what you expect, the fix is almost always "the file never actually landed" — verify with `find . -name "<file>"` first, don't assume a code bug. When downloads keep failing, paste the full file content directly in the chat as a fenced code block instead of relying on the download link.
- **A successful build is not proof of correctness.** This session hit a real `Uncaught ReferenceError: Cannot access 'pipelineStatus' before initialization` — a temporal-dead-zone bug that `npm run build` could never catch, because JS only checks this at runtime. Always ask for the actual browser/console result after a build succeeds, not just the build output.
- **One change at a time. Ship it, ask for the real build/test result, wait for confirmation before moving to the next thing.**

## What's confirmed working right now

- `App.jsx` is a thin composition layer (services/hooks/components), fully wired, build-verified (34 modules).
- A real Kubernetes Postgres deploy was successfully triggered through the UI tonight — 3/3 pods `Running`, PVCs `Bound`, `state.env` written. Proves the whole chain (`PipelineModal` → `usePipeline` → `executeAction` → Go backend → real script) genuinely works for at least one path: **Database Operations, Postgres, Kubernetes scope, Deploy.**

## The one thing that's fixed but NOT YET build-verified — do this first

**Root cause found:** the frontend's `src/proxy.js` was updated to route Kubernetes-scope Database and Observability actions to `/api/v1/platforms/kubernetes/{deploy,validate,destroy}/:platform` — but the Go backend never had matching routes. Every Kubernetes-scope click for anything other than the one proven Postgres path was hitting a dead end, silently displaying `usePipeline.js`'s own fallback text, `"No logs found."` (not a real error — just what shows when a response comes back without a real `output` field, e.g. from an unmatched route).

**Fix already written, not yet applied or tested:**
- New file: `ui/backend/routes/platform_kubernetes.go` — registers `/api/v1/platforms/kubernetes/{deploy,validate,destroy}/:platform`, resolving to `bash db-platform/<platform>/deploy/kubernetes/<action>.sh`.
- **Deliberately scoped to `postgres`/`mysql`/`mongodb` only** — confirmed via direct `ls` that all three have `deploy.sh`/`destroy.sh`/`validate.sh` at that exact path. Anything else (sybase, infrastructure, observability tools) gets an honest `[NOT IMPLEMENTED]` response, not a guessed script path.
- **Sybase has no Kubernetes path at all** — real deployment there is VM-based via Ansible, confirmed earlier this session. Not a gap, don't try to add one.
- **Observability tools (newrelic/pmm/splunk) are intentionally excluded from this file**, even though `proxy.js` routes them to the identical URL pattern. Confirmed this session that New Relic's real Kubernetes script is `observability/newrelic/deploy/kubernetes/deploy_newrelic_stack.sh` — different name, different root directory, not the clean `deploy.sh` convention the three databases share. Wiring these needs separate, per-tool script-path verification (same discipline: check `ls observability/<tool>/deploy/kubernetes/` for real names before writing anything — do not assume `deploy.sh` works for these).
- Small addition to existing `ui/backend/routes/register.go` — one line calling `RegisterPlatformKubernetes(r)`.

**Your first task:** get both files actually onto the user's machine (verify with `find`/`grep`, don't assume the last chat's download worked), then:
```bash
cd ui/backend
go build ./...
```
If it builds clean, the binary needs rebuilding and the stack restarted (`./manage-stack.sh stop && ./manage-stack.sh start`) before the fix is live — a `go build` alone doesn't restart the already-running process.

**Then actually test it** — Database Operations, select **Postgres**, Kubernetes scope, action **Validate** (a cheap, safe one to try first, distinct from the Deploy path already proven). Confirm real script output appears in the Activity tab, not "No logs found."

## Once that's confirmed, resume the interrupted smoke-test

Still genuinely untested, in priority order:
1. **Observability Suite → New Relic → Deploy, Kubernetes scope** — should now correctly show the `[NOT IMPLEMENTED]` message (a real, honest response) rather than the confusing "No logs found."
2. **Connection Info panel** (`🔑 Show Connection Info` button) — never manually tested this session.
3. **Cluster Infrastructure modal** (Multi-Cloud scope only) — all three action buttons (`Deploy Kubernetes`, `Destroy Kubernetes Cluster`, `Destroy Infrastructure`) were wired correctly but never actually clicked/tested. **Known separate bug, already flagged, not yet fixed:** the Multi-Cloud branch in `proxy.js` routes to `/api/v1/orchestrator/deploy/${platform}` and `/destroy/${platform}` as if they're real endpoints — they aren't; `deploy`/`destroy`/`validate` for Multi-Cloud only exist as preview cases inside `/api/v1/orchestrator/plan`. Expect these three buttons to fail, and that failure is a known, separate, pre-existing issue — not something this session's frontend work caused.

## Two real, unread files worth investigating next (found this session, never opened before now)

- **`components/ConnectionInfoPanel.jsx`** — already exists, well-built, properly wrapped, and looks like a faithful (nicer, actually) rewrite of the Connection Info JSX still sitting inline in `App.jsx` today. Has exactly one bug: `import { styles } from "../styles/uiStyles"` — that file is confirmed broken (no export statement, unrelated stray imports) — same fix as `PipelineModal`/`LiveLogsModal`/`ContainersTab` needed earlier: convert to `styles` as a prop instead. Low-risk, same pattern as the whole panel-wiring stage — safe to wire in following that exact playbook.
- **`hooks/useRuntime.js`** — same bare-code-no-wrapper bug as every other hook found broken this session, but the *content* is real and significant: it's the scope-management logic (`checkWorkloadStatus`, `handleScopeChange`, `dbActionBlocked`, `synchronizeDockerEnvironment`) rewritten to use `dispatch({type: "SET_SCOPE", ...})` etc. against the real, genuinely-wired `platformReducer.js`/`initialState.js`/`PlatformProvider.jsx` (also confirmed real and correctly built this session, just never connected to `App.jsx`). **This is a bigger decision, not a quick fix** — activating it means committing to the Context/reducer architecture over the current hooks+props pattern, which the user has discussed wanting eventually (see the "PlatformContext" / state-driven-not-parameter-driven direction document, if it's available to you). Don't touch this without an explicit decision to take on that bigger migration — flag it, don't guess at it.

## Do NOT touch without a real decision to expand scope

- `components/SettingsModal.jsx` — real component, for a feature (`/api/v1/settings`) that exists nowhere in the app or backend.
- `styles/uiStyles.js` — confirmed broken, nothing in the working chain depends on it anymore.
- The older `components/layout/`, `components/console/`, `components/platform/`, `components/workspace/`, `components/shared/` architecture — never traced, likely an abandoned earlier refactor attempt, disconnected from the live app.
- `keep_App.jsx` (or similarly named backup files) — old broken snapshots kept as reference, not live.
