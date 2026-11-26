# Cloud ownership guard

One shared deployment per cloud, owned by one environment at a time.

- **Library:** `platform/lib/cloud_owner.sh`
- **Wired into:** `platform/cloud/{aws,azure,gcp}/orchestrator/{deploy,destroy}.sh`
- **Decided:** 23 Nov 2026
- **Record of the work:** `docs/history/2026-W47-environments-and-repo-sync.md`

---

## 1. The problem

RunShore runs in three environments: Mac (`macos`), Linux Lima VM (`linux-k3s`) and Windows WSL2 (`wsl-k3s`). All three use the **same** Terraform state per cloud and the **same** cluster names:

| Cloud | State | Cluster |
|---|---|---|
| AWS | `s3://dbplat-tfstate-<account>-<region>`, key `eks/dev/` | `database-assessment-platform-eks` |
| Azure | storage account `dbplattf<hash>`, container `tfstate`, key `aks/dev/` | `database-assessment-platform-aks` |
| GCP | `gs://dbplat-tfstate-<project>`, prefix `gke/dev` | `database-assessment-platform-gke` |

So they don't create duplicate clusters; they **share** one per cloud. Terraform's state lock stops two applies at *the same moment*. Nothing stopped one environment, one after another, from **destroying or redeploying a cluster another environment had deployed and loaded with databases**.

---

## 2. Decisions (23 Nov 2026)

| Question | Decision | Rejected alternative |
|---|---|---|
| Where is ownership recorded? | **Next to the Terraform state**, as `runshore-owner.json` in the location `backend_override.tf` points to | Kubernetes ConfigMap in the cluster: other environments would need cluster credentials, and it can't be read before the cluster exists |
| What does it block? | **Phase 1: every cloud Deploy and Destroy**: infrastructure, Kubernetes, storage, metrics, all databases, all monitoring tools | Every changing action at once (failover, workload, restore, about 20 more entry points): phase 2 |
| Stale owner? | **Explicit takeover only.** Ownership never expires by itself. | Expiry after a set time |
| Multi-cloud "session mode"? | **Not built.** Ownership is per cloud, so one environment can still own all three by deploying each. "Multi-cloud" is shown through the per-cloud demo stories. | A mode that claims all three clouds at once |

---

## 3. How it works

**The record** holds identity and times only, no secrets:
```json
{
  "env": "wsl-k3s",
  "label": "Windows WSL2",
  "host": "<laptop-name>",
  "repo": "/home/<win-user>/platform-db-win-rel_v1",
  "claimed_at": "2026-11-23T15:10:09Z",
  "last_action": "deploy postgres",
  "last_at": "2026-11-23T15:40:00Z"
}
```
An environment is identified by **git branch + host name**. The branch comes from `git symbolic-ref --short HEAD` in the repo running the action.

**The orchestrator chain.** Every cloud orchestrator starts with the same guards, in this order:
1. `cloud_region.sh`
2. `deploy_identity_guard.sh`
3. `cloud_login.sh`
4. `cloud_platform_access.sh`: the state bucket exists and the CLI is logged in
5. **`cloud_owner.sh <cloud> guard <deploy|destroy> <target>`**

The guard decides as follows:

| Record | Deploy `infrastructure` / `full` | Any other deploy | Any destroy |
|---|---|---|---|
| none | **claim**, then run | run (no claim) | run |
| this environment | run (refresh `last_action`) | run | run |
| **another environment** | **refuse** | **refuse** | **refuse** |
| **cannot be read** | **refuse** (fail-closed) | **refuse** | **refuse** |

**Release.** Ownership is released when a cluster-level destroy (`infrastructure`, `kubernetes`, `full`) is **verified clean**:
- AWS: `finalize_destroy.sh` returns 0.
- Azure and GCP: `check_clean.sh` passes.

A failed or incomplete destroy **keeps** ownership. Destroying just a database or a monitoring tool keeps it too.

**Refusal message**, which appears in the Activity log:
```
[STOP] AWS is owned by Windows WSL2 (<laptop-name>, branch wsl-k3s) since 2026-11-23T15:27:37Z.
       This environment is Mac (<win-user>, branch macos). deploy mysql refused.
       Run it in the owning environment, or use Take ownership if that environment is gone.
```

---

## 4. Commands

Run these in the repo of the environment you're in:

| Task | Command |
|---|---|
| Who owns each cloud | `bash platform/lib/cloud_owner.sh aws status` (or `azure`, `gcp`), or `status --json` |
| Take ownership (the owner is gone) | `bash platform/lib/cloud_owner.sh aws takeover --yes`. It records the previous owner in `last_action`. |
| Release by hand (after a manual teardown) | `bash platform/lib/cloud_owner.sh aws release` (owner only) |
| Emergency: skip the check once | `RUNSHORE_OWNER_GUARD=off bash platform/cloud/aws/orchestrator/destroy.sh infrastructure`. A loud warning is printed. |

**Exit codes:** `0` OK, `2` usage, `3` refused (owned by another environment), `4` the record can't be read or written.

**No shared state yet** (no `backend_override.tf`, because that cloud's CLI was never logged in on this machine): ownership isn't tracked, and the action is allowed with an `[INFO]` line.

---

## 5. Testing record (23 Nov 2026)

Tested with stand-in `aws`, `gcloud` and `az` CLIs backed by a local object store, and two simulated environments (Mac and Windows):

| Test | AWS | Azure | GCP |
|---|---|---|---|
| Claim on infrastructure deploy; no claim on a database deploy | ✓ | ✓ | ✓ |
| Other environment refused (deploy and destroy) | ✓ | ✓ | ✓ |
| Owner's own actions allowed | ✓ | ✓ | ✓ |
| Only the owner can release | ✓ | ✓ | ✓ |
| Takeover records the previous owner | ✓ | ✓ | ✓ |
| Record unreadable → refuse; override → allowed with a warning | ✓ | ✓ | ✓ |
| **Real edited orchestrators** refuse before any teardown or verification step | ✓ | ✓ | ✓ |
| **Real edited finalize**: verified clean → released; failed clean-check → kept; database destroy → kept | ✓ | ✓ | ✓ |

**Bug found and fixed in testing:** environment detection with `git rev-parse --abbrev-ref HEAD` produced a two-line value on a detached HEAD or a repo with no commits, so an environment wouldn't recognise its own record. It now uses `git symbolic-ref --short -q HEAD` and a single-line fallback.

**Live check** with the real CLIs, read-only: `runshore-owner-livecheck.sh` runs `status` for all three clouds on the Mac. To be run before the first real cloud deploy with the guard.

---

## 6. Phase 2, 25 Nov 2026: claim fix, read-only endpoint, real test

**Gap found in a real deploy.** Windows (`wsl-k3s`) ran DEPLOY on AWS from the UI. The guard
allowed it (AWS had no owner) but did not claim ownership: it only claimed for the targets
`infrastructure` and `full`, while the UI's DEPLOY sends `kubernetes`, which creates the cluster on
AWS (`run_kubernetes`), Azure (`all|infrastructure|kubernetes`) and GCP (bootstrap deploy) alike.
During that deploy Linux still saw "no owner" and could have deployed or destroyed the same cluster.

**Fix** (`platform/lib/cloud_owner.sh`, all three clouds): **any deploy with no owner claims ownership**
for the deploying environment. Refusals for other environments and release after a verified-clean
destroy are unchanged. Tested with a stand-in S3: old script "no owner" after deploy `kubernetes`;
new script claims, the other environment's deploy and destroy are refused (exit 3), the owner's
database deploy is allowed, release clears the record.

**Read-only endpoint** (`ui/backend/routes/cloud_owner.go`): `GET /api/v1/cloud-owner` reads AWS,
Azure and GCP in parallel with `cloud_owner.sh <cloud> status --json` (40 s limit each, 60 s cache,
`?refresh=1` reads again). Per cloud: owned (label, env, host, last action, `mine`), free,
not tracked (this machine has not connected to that cloud's shared state yet: owner unknown here,
not "free"), or an error. 5 Go tests; live on Mac, Linux and Windows.

**Real test, 25 Nov 2026** (AWS account 772054156942, eu-west-2):
1. Windows: keys entered with `bash setup/setup.sh` (AWS), `READY TO DEPLOY`; DEPLOY from the UI.
2. Both machines read the same record `s3://dbplat-tfstate-772054156942-eu-west-2/eks/dev/runshore-owner.json`.
   The record was missing after the deploy (the gap above).
3. Fix synced after the deploy finished; Windows recorded ownership of the cluster it built:
   `cloud_owner.sh aws takeover --yes` -> `[OK] AWS ownership taken by Windows WSL2 (<laptop-name>); previous owner: none`.
4. Endpoint: Linux `AWS owned by Windows WSL2 (wsl-k3s, host <laptop-name>)`; Windows the same plus `<- THIS environment`.
5. Linux `cloud_owner.sh aws guard deploy kubernetes` -> `[STOP] AWS is owned by Windows WSL2 ... deploy kubernetes refused`, exit 3.
6. Windows DESTROY (verified clean) released ownership: both machines then read `AWS free (no owner)` (07:36).

**Known limit:** each cloud CLI call in the guard has a 30 s limit. On the 8 GB laptop during a
deploy one status read took 36.8 s and reported "cannot read the ownership record". Reads take
about 1-2 s otherwise. To be raised with the UI work.

## 7. Phase 2, still to build

- **UI:** owner chip per cloud scope (owned / free / not connected here / unknown), plus a confirmed **Take ownership** button backed by a Go endpoint that calls `cloud_owner.sh … takeover --yes`.

- **More actions:** extend the check to the other changing actions on a cloud scope (failover, replication test, workload, restore, insights).
- **ADMIN:** bucket names and the Azure subscription currently come from `backend_override.tf`, which is generated from the logged-in CLI. When ADMIN becomes the source of cloud identity (handover priority 5), the guard keeps working unchanged, because it reads whatever `backend_override.tf` says.
