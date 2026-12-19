# Prompt: Fix scope isolation (Docker deploy running Kubernetes validation) + verify repo drift

You're picking up a React + Go platform-orchestration UI mid-investigation. A real, reproduced bug was reported: **deploying Postgres in Docker scope triggered Kubernetes-specific validation (StorageClass, Metrics Server, CNPG) even though Postgres was already running in Kubernetes scope, and the deploy went through despite already being deployed elsewhere.** Two active hypotheses are mid-verification, plus significant repo drift was just discovered that hasn't been read yet. Follow the same discipline used to get this far: read real, current files before touching anything, one change at a time, verify against evidence, never guess script paths or file contents.

## The two real, open bugs — pick these up first

### Bug 1: Docker deploy inheriting Kubernetes dependency validation (reported, not yet root-caused)

**Strong, testable hypothesis, verification was requested but not yet returned:** a new file, `ui/backend/platform/orchestrator_execution.go`, was just discovered. It's genuinely new — implements real `DeployHandler`/`DestroyHandler` for Multi-Cloud (`POST /api/v1/orchestrator/deploy/:platform`), calling `tools/orchestrator_deploy_platform.sh %s` directly via `execution.RunScript`. This **corrects an earlier, now-outdated finding from this session** that these Multi-Cloud execution routes never existed — they do now.

The hypothesis: if the **existing Docker-scope handler** (`runPlatform`, in `ui/backend/routes/platform.go`) calls that *same* script (`tools/orchestrator_deploy_platform.sh`), and the script itself does unconditional Kubernetes-dependency convergence internally regardless of which scope invoked it, that would explain the whole reported symptom — one shared script, two callers, no scope-awareness inside the script.

**Run these two commands first, before anything else:**
```bash
grep -n "orchestrator_deploy_platform" ui/backend/routes/platform.go
cat tools/orchestrator_deploy_platform.sh
```
If `routes/platform.go` calls the same script, and that script's own logic doesn't branch on scope before running Kubernetes-specific validation steps, that's the confirmed root cause — the fix belongs in the shell script (branch on scope early) or in giving Docker and Kubernetes genuinely separate scripts, not in either Go handler.

### Bug 2: Cross-scope "already deployed" check doesn't see across scopes (confirmed, not yet fixed)

Real, reproduced: `selectedDBDeployed` (the check meant to block deploying something that's already running) is computed from `containerList`, which is fetched **scoped to whichever domain is currently selected** — confirmed from `synchronizeDockerEnvironment`'s real request body: `{target: 'system', action: 'LIST_ACTIVE', scope: domainScope}`. Postgres running in Kubernetes scope is invisible to Docker scope's `containerList`, so the deployed-check reports `false` and nothing blocks a duplicate deploy.

**This logic has since moved** — a fresh `grep` found it now lives in one or more of these newer hooks (not confirmed which, or whether it's duplicated across several):
```
ui/frontend/src/hooks/useActionGuards.jsx
ui/frontend/src/hooks/useContainerInventory.js
ui/frontend/src/hooks/useRuntime.js
ui/frontend/src/hooks/usePipeline.js
```
Read all four before touching any of them — don't assume which one is the real, live source versus a duplicate/superseded copy (this repo has repeatedly had multiple versions of the same logic coexisting, only one of which is actually wired in).

## Significant repo drift discovered this session, not yet read — read before assuming anything about current state

**Frontend `hooks/` has grown substantially since this was last verified.** Previously confirmed: `usePipeline.js`, `useConnectionInfo.js`, `useLiveLogs.js`, `usePlatform.js` (all individually verified/fixed earlier this session). **Now also present, never read:**
```
useScopeManagement.js
useActionGuards.jsx
useContainerInventory.js
useInfrastructureActions.jsx
useTeardown.jsx
useContainersTab.jsx
useClipboard.jsx
useWorkloadStatus.js
useScope.js
useRefresh.jsx
```
Open question worth checking directly: is `useRuntime.js` (found earlier, confirmed to contain real scope/workload-status logic written against the `platformReducer.js` dispatch pattern, never wired into `App.jsx`) now **superseded** by some combination of `useScopeManagement.js` + `useContainerInventory.js` + `useWorkloadStatus.js`? Or are these genuinely independent, uncoordinated parallel attempts? Don't assume — read them.

**Backend has several new packages, none read yet:**
```
ui/backend/scope/       (provider.go, persistence.go, service.go, interface.go, lock.go, doc.go, manager.go)
ui/backend/model/       (provider.go, scope.go)
ui/backend/plan/        (routes.go)
ui/backend/catalog/     (validation.go)
ui/backend/platform/cloud/
ui/backend/platform/kubernetes/
```
The `scope/` package in particular looks like it could be genuine, deliberate backend work toward real scope-state management (possibly connected to the `PlatformContext`/reducer direction on the frontend) — or it could be another disconnected scaffold, same pattern as `PlatformProvider.jsx` being fully built but never wired in, found earlier this session. Read `scope/manager.go` and `scope/service.go` first — those names suggest the actual logic, `interface.go`/`doc.go` are more likely just contracts/documentation.

## Also still pending from before this drift was discovered

- **`ui/backend/routes/platform_kubernetes.go`** (Kubernetes-scope Database deploy/validate/destroy for postgres/mysql/mongodb, resolving `db-platform/<platform>/deploy/kubernetes/<action>.sh`) was written and shipped, but **never build-verified** — no Go compiler available in the assistant's sandbox. Confirm it's actually in place (`find . -name platform_kubernetes.go`) and run `go build ./...` before trusting it works.
- Observability tools' (newrelic/pmm/splunk) Kubernetes-scope routing was deliberately left unwired — confirmed New Relic's real script is `observability/newrelic/deploy/kubernetes/deploy_newrelic_stack.sh`, not the generic `deploy.sh` pattern the three databases share. Needs the same per-tool script-path verification before wiring.
- `components/ConnectionInfoPanel.jsx` — real, well-built, one confirmed bug (imports from broken `styles/uiStyles.js`, needs converting to `styles`-as-prop like every other panel), never wired into `App.jsx`.
- Multi-Cloud's `PipelineModal` typed-confirmation safety gate (must type "platform-eks-dev" to confirm a destroy) — still real and intact, worth re-confirming it still gates the *new* `orchestrator_execution.go` execution routes now that they're real, not just the old preview-only `/plan` endpoint.

## Rules that got this far — keep following them

- **Never guess a script path or file's content — read it first.** Every real bug found this session (broken `styles` imports, a missing `PlatformProvider` wiring, mismatched export syntax, this scope-contamination issue) was found by reading actual current files, not by assuming based on a name or an earlier session's memory.
- **This repo drifts constantly and silently.** Files shown as "existing" in one check have repeatedly turned out substantially different — bigger, rewritten, or duplicated — by the next check. Always re-read before editing, never trust a description from earlier in any conversation (including this prompt) over the actual current file content.
- **File downloads to the user's machine fail silently and often.** Verify with `find`/`grep` on their machine before assuming a shipped fix actually landed. When downloads keep failing, paste full file content directly as a fenced code block instead.
- **A successful build is not proof of correctness.** A real `Uncaught ReferenceError` runtime bug survived a clean build earlier this session — always ask for the actual browser/runtime result, not just the build output.
- **One change at a time. Ship it, ask for the real result, wait for confirmation before moving to the next thing.** The breakages all session came from large, ungrounded rewrites; the fixes that held were narrow and verified.
