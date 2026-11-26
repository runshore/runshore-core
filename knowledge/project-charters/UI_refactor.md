# Continuation Brief — Database Assessment Platform

Paste this whole document as the first message in a new conversation to
resume exactly where this session left off.

---

## Working Rules (mandatory, carried over from the original brief)

- Do not blindly modify files. Inspect first, report what you find.
- Do not invent APIs, files, routes, providers, or architecture.
- Preserve working functionality. Do not reintroduce deprecated concepts.
- Do not use "multicloud" as a provider. `local` and `cloud` are grouping
  concepts, not execution providers.
- Concrete execution providers are exactly: `docker`, `kubernetes`, `vm`,
  `aws`, `azure`, `gcp`.
- Cloud Kubernetes implementations: `aws` → EKS, `azure` → AKS, `gcp` → GKE.
- The platform stays platform-agnostic at the assessment layer.
  Database-specific implementation belongs under database/platform-specific
  areas, not generic UI scope logic.
- Do not hardcode cloud resources into React. The UI should consume the
  backend's scope contract.
- No chatbot-centric architecture. AI remains a service capability, not
  the application's architectural centre.
- Every modification must leave the project compiling.
- When proposing a replacement file, provide the COMPLETE file, never a
  patch or fragment.
- One controlled stage at a time. After each change, stop and give the
  exact build/test commands to run. Do not proceed to the next file until
  the current stage is confirmed working.

## Current Real State (confirmed, not assumed)

- **Repo root**: `<repository root>`, macOS
  Intel, 32GB RAM.
- **`cloud/` has been migrated to `platform/cloud/`** (aws/azure/gcp/
  kubernetes/helm/terraform/runtime/README.md). All real path references
  in `tools/orchestrator_*.sh` and `ui/backend/platform/verify.go` were
  rewritten and confirmed. `ui/backend/platform/destroy_plan.go`'s
  references are comments only (prose), deliberately left unrewritten.
  `go build ./...` confirmed clean after this migration.
- **Azure AKS deployed successfully under the new `platform/cloud/azure/`
  path** — `database-assessment-platform-aks` in resource group
  `database-assessment-platform-rg`, cluster ID confirmed via real
  Terraform apply output (4 resources added). AWS EKS and GCP GKE were
  both previously proven (deploy + destroy) before this migration, per
  the user's own report.
- **A local Kubernetes cluster now also exists via Lima** (not UTM, not
  VirtualBox — both were tried and abandoned as flaky/too heavy).
  Rocky Linux 9, 3 nodes (1 control-plane + 2 workers), manually
  bootstrapped with real `kubeadm init`/`kubeadm join`, Flannel CNI.
  Scripts now live at `platform/local/lima/{deploy,destroy,validate}.sh`
  + `{control-plane,worker-1,worker-2}.yaml`, fully idempotent, tested.
  kubeconfig context: `lima-k8s-admin@lima-k8s`, merged additively into
  `~/.kube/config` (does not clobber EKS/GKE/AKS/k3d/docker-desktop
  contexts). A real bug was found and fixed during bootstrap: kubelet
  defaulted to the wrong NIC on Lima's dual-network setup, giving every
  node the same internal IP — fixed via explicit `--node-ip` per node.
- **`ui/backend/scope/` is a real, complete, already-correct backend**
  implementing exactly the target 6-provider model (`docker/kubernetes/
  vm/aws/azure/gcp`, `local`/`cloud` derived not stored). Routes:
  `GET/PUT /api/v1/scope`, `GET /api/v1/scope/options`. Confirmed wired
  via `main.go` → `routes.RegisterAll` → `RegisterScope`. Persists to
  `runtime/state/scope.json`. Per-provider kubectl context reconciliation
  exists for kubernetes/aws/azure/gcp; docker and vm are no-ops today.
- **The frontend is NOT yet updated to match.** `initialState.js`'s
  `byScope` still uses the legacy 3-way model (`docker`/`kubernetes`/
  `multicloud`). `App.jsx`'s scope selector is 3 hardcoded radio buttons
  + a conditional AWS/Azure/GCP chip row (Azure/GCP shown disabled with
  stale "Phase 3/4, no scripts exist" messaging — contradicted by the
  Azure deploy that just succeeded). `useScopeManagement.js` POSTs to
  `http://localhost:9999/api/scope` — wrong path (missing `/v1/`) and
  wrong method (backend only registers PUT) — confirmed still broken
  even after a recent edit to that file (the edit only added an
  explanatory comment, not a code fix, and the comment itself
  misdescribes the backend's real behavior, e.g. claims a `"multicloud"`
  case exists in `reconcileContext()` — it doesn't).
- **A Phase 1 (read-only) investigation was completed and delivered** —
  full 6-section report covering: current scope contract, provider model,
  frontend scope flow trace, legacy concepts found (9 frontend files
  still reference `"multicloud"`; a byte-identical duplicate
  `hooks/platformApi.js` exists alongside the real, imported
  `services/platformApi.js`), architecture mismatches, and a dependency-
  ordered refactor sequence. No files were modified during this
  investigation, per the working rules.
- **Naming resolved**: the backend's real provider ID is `vm`
  (`model.ProviderVM`), not `lima`. Lima is the current concrete
  implementation of the `vm` provider; the contract itself is generic.

## Recommended Refactor Order (from the Phase 1 report, dependency-derived)

1. Frontend API client — add real `getScope()`/`getScopeOptions()`/
   `setScope(provider)` to `services/platformApi.js` (the live copy —
   NOT `hooks/platformApi.js`, confirmed orphaned/never imported).
2. Frontend state shape — expand `initialState.js`'s `byScope` to the
   six real providers, remove `multicloud` as a value. Highest blast
   radius; must land before any component can select `vm`/`aws`/
   `azure`/`gcp` without breaking.
3. `useScopeManagement.js` — switch to the new API client, make
   `dispatch` conditional on backend success (currently unconditional
   even on fetch failure).
4. Scope selector UI in `App.jsx` — replace the hardcoded radios/chips
   with something driven from `GET /api/v1/scope/options`.
5. The 9 files still referencing `"multicloud"` literally — each needs
   its own read; some may have real logic assuming "cloud only ever
   means AWS" (`ContainersTab.jsx`, `useContainerInventory.js` flagged
   as worth checking specifically).
6. Decide + implement `vm` provider kubectl context reconciliation on
   the backend (`scope/manager.go`'s `reconcileContext()` currently
   treats `vm` as a no-op, unlike kubernetes/aws/azure/gcp which each
   have a real switch function). Open design question, not yet answered:
   should selecting `vm` scope switch kubectl to `lima-k8s-admin@lima-k8s`
   automatically?
7. Cleanup: remove orphaned `hooks/platformApi.js` and stale
   `routes/register.go.bak` — only after the above is confirmed stable.

## Immediate Next Step

Start Phase 2 at item 1 above: propose the complete replacement
`services/platformApi.js` adding the three new scope functions, alongside
everything already in that file (confirmed live, used by
`DiscoveryPanel.jsx`, `ContainersTab.jsx`, `usePipeline.js` — do not lose
any existing exports). Stop after that one file and wait for confirmation
(`npm run build` or equivalent) before moving to item 2.

## Known Gaps in This Investigation (be upfront if asked)

Phase 1 did not read: `ui/backend/platform/` (beyond `destroy_plan.go`/
`verify.go`), `ui/backend/discovery/`, `ui/backend/state/`,
`ui/backend/inventory/`, `ui/backend/ai/`, or `ui/backend/plan/` — all
referenced from `main.go` but not supplied. There could be additional
scope-adjacent logic in these not yet accounted for.
