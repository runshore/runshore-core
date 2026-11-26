# RunShore repository sync

How the three RunShore environment repositories are kept in step, using git with GitHub as the hub.

- **Tool:** `tools/repo-sync.sh`
- **Run it on:** the Mac. It reaches Linux and Windows by itself.
- **Introduced:** 21 November 2026

```bash
bash ~/platform-db-macos-rel_v1/tools/repo-sync.sh
```

---

## 1. Why this exists

RunShore runs in three separate environments, each with its own repository and runtime:

| Environment | Machine | Repository | Branch | Role |
|---|---|---|---|---|
| Mac | MacBook | `~/platform-db-macos-rel_v1` | `macos` | **Master/reference.** Every change is made here first. |
| Linux | Lima VM `runshore-linux` on the Mac | `/home/<mac-user>.linux/platform-db-linux-rel_v1` | `linux-k3s` | Linux (Ubuntu 24.04 + k3s) deployment and validation |
| Windows | WSL2 distro `RunShore-Ubuntu-24.04` on laptop `runshore-laptop` | `/home/<win-user>/platform-db-win-rel_v1` | `wsl-k3s` | Windows-hosted Linux (WSL2 + k3s) deployment and validation |

Before this tool, changes reached Linux and Windows through one-off bundle files and WIP snapshots. The bundle remotes (`mac-bundle`, `linux-source` and `previous-wsl`) are still present but are no longer used. `repo-sync.sh` makes the route repeatable, logged and safe to re-run.

**Not ArgoCD.** ArgoCD syncs *Kubernetes manifests* from git into a cluster. It does not sync source repositories between machines. It may be useful later for deploying RunShore workloads into k3s, EKS, AKS or GKE from git. Keeping the repos themselves in step is plain git.

---

## 2. The model

```
                 GitHub: the RunShore 1 repository
                 ┌──────────────────────────────────┐
   push macos ──►│ macos     linux-k3s     wsl-k3s   │
                 └────┬──────────▲─────────────▲────┘
                      │ fetch +  │ push        │ push
                      │ merge    │             │
          ┌───────────┴──────┐   │             │
          ▼                  ▼   │             │
   Linux repo (linux-k3s) ───────┘    Windows repo (wsl-k3s)
```

- **One direction:** `macos` → `linux-k3s` and `macos` → `wsl-k3s`. Nothing flows back into `macos` automatically.
- **Merge, not overwrite.** A commit made only on Linux or only on Windows (an environment-specific fix) stays on that branch and is kept through later syncs.
- **`master` is not touched.** GitHub's `master` currently points at `e22c737`, a commit the Mac does not have. It is left alone until someone decides what it should be.
- **No force-push, ever.**

---

## 3. What one run does

Every step is **idempotent**: a re-run with nothing new changes nothing.

### Step 0. Reachability
- Lima VM: `limactl shell --workdir / runshore-linux true`
- Windows laptop: `ssh runshore-laptop echo ok`

An environment that can't be reached is skipped and reported. The others still sync.

### Step 1. Windows GitHub access (first run only)
The Windows repo was created from bundle files, so it has no `origin` and no GitHub key. On first run, the tool does the following inside WSL as `<win-user>`:

1. Creates `~/.ssh/runshore_github_ed25519`, an ed25519 key without a passphrase, if it doesn't exist.
2. Adds `github.com` to `~/.ssh/known_hosts`, **only if** its host key fingerprint matches GitHub's published Ed25519 fingerprint `SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU`. On a mismatch it stops.
3. Adds `Host github.com / IdentityFile …/runshore_github_ed25519 / IdentitiesOnly yes` to `~/.ssh/config`.
4. Registers the **public** key on GitHub as a **deploy key with write access on this repository only**, titled `RunShore WSL RunShore-Ubuntu-24.04 (runshore-laptop)`:
   - if the Mac's `gh` CLI is logged in: `gh repo deploy-key add … --allow-write`
   - otherwise the tool prints the key and the page to paste it into (`https://github.com/runshore/runshore-v2/settings/keys/new`), with "Allow write access" ticked, and waits for `y`.
5. Confirms access with `git ls-remote`.

A deploy key can reach this one repository only. It can't reach your other repositories or your GitHub account. To revoke it, delete it under **Repository → Settings → Deploy keys**.

### Step 2. Mac: `macos` → GitHub
- The Mac repo must be on `macos`; otherwise the tool stops.
- **Secrets guard:** if any credential-type file is tracked, or would be picked up by `git add -A`, the tool lists it and stops before committing or pushing. See section 6.
- Uncommitted work is **listed**. It's committed as `repo-sync: Mac working tree at <time>` only after you type `y`, and the commit body lists every file. If you answer anything else, the tool stops, because the sync only ships committed work.
- `git push -u origin macos`. If GitHub has a newer `macos`, the push is rejected and the tool stops.

### Steps 3 and 4. Linux, then Windows
Inside each repo:

| Check / action | Behaviour |
|---|---|
| Branch | Must be the environment's own branch. The tool never switches branches. |
| `origin` | Added if missing. If it points somewhere else, the tool stops. |
| `git fetch origin` | Reads GitHub. |
| Uncommitted edits | Each changed file is compared byte-for-byte with `origin/macos`. **Identical** edits are copied to `logs/repo-sync/dropped-<time>/` and dropped, because they arrive in the merge anyway. **Any other** change stops the sync for that repo, and nothing is changed. |
| Own branch on GitHub moved | Fast-forwarded if possible. If it has diverged, the tool stops. |
| Merge | `git merge --no-edit origin/macos`. If the branch already contains it: nothing to do. |
| Conflict | `git merge --abort`. The repo goes back exactly as it was, and the conflicting files are listed. |
| File `macos` stopped tracking and now ignores | The local copy is **kept**, now untracked, instead of being deleted by the merge. A safety copy also goes to `logs/repo-sync/kept-<time>/`. Typical case: a per-environment `.env`. |
| Push | `git push -u origin <branch>` |
| Report | `before → after` and the file count. Frontend changes are reloaded by Vite on its own. |
| **Go backend changed** (23 Nov) | Rebuilt on that machine with the steps of `tools/environments/runshore-rebuild-backend.sh`: `go vet` and the `routes` tests, then a build with a backup, swapped in only on success, then `systemctl restart runshore-stack`, and the UI must answer 200 within 120 s. A failed test keeps the old binary, and the summary says so. Off: `RUNSHORE_SYNC_REBUILD=off`. `RUNSHORE_TEST_SKIP=<TestName>` skips one named test (logged). |

The tool restarts RunShore on Linux and Windows **only** to rebuild a changed Go backend. **The Mac is never rebuilt**: changes start there, so build and test them yourself before syncing.

---

## 4. Day-to-day use

1. Make and test the change in the **Mac** repo (`macos`).
2. Run the sync on the Mac:
   ```bash
   bash ~/platform-db-macos-rel_v1/tools/repo-sync.sh
   ```
3. Read the summary:
   ```
   Windows GitHub access : OK
   Mac     macos : OK <sha> pushed
   Linux   linux-k3s : OK <before>-><after>
   Windows wsl-k3s : OK <before>-><after>
   ```
4. If the Go backend changed, Linux and Windows are rebuilt and restarted by the sync (`Linux backend : OK`, `Windows backend : OK`). If a rebuild failed, fix the cause, then run `bash tools/environments/runshore-rebuild-backend.sh`. A re-sync doesn't retry, because the merge is already done.
5. Test in Linux and Windows separately. Only one of Mac or Linux can run the UI at a time, because both use the Mac's ports 5173, 9999 and 8080. Windows is independent.

---

## 5. When it stops: what to do

| Message | Meaning | Fix |
|---|---|---|
| `STOPPED by secrets guard` | A credential-type file is tracked, or would be added | Ignore it and `git rm --cached` it (section 6), then re-run |
| `Mac repo is on 'X', not 'macos'` | Wrong branch checked out on the Mac | `git switch macos`, then re-run |
| `Not committed. Stopping` | You answered no to the commit prompt | Commit what you want, or re-run and answer `y` |
| `FAIL push (GitHub has newer macos?)` | Someone pushed `macos` from elsewhere | `git fetch origin && git log macos..origin/macos`, then merge or rebase by hand |
| `checked out branch is 'X', expected 'Y'` | That environment is on another branch | Switch it back in that environment, then re-run |
| `uncommitted local work` | Real local edits that `macos` doesn't have | Commit them on that branch (an environment-specific change), or copy them to the Mac and commit there |
| `local … and origin/… have diverged` | That branch was changed both locally and on GitHub | Resolve by hand in that environment |
| `merge conflict with origin/macos - merge aborted` | Environment-specific commit clashes with Mac | The repo is unchanged. Resolve in that environment: `git merge origin/macos`, fix the files, commit, push. Then re-run. |
| `git fetch origin failed` / `Windows -> GitHub: still NO access` | GitHub key or network | Re-run (step 1 is idempotent). Check the deploy key exists on GitHub. |
| `Lima VM: NOT reachable` / `Lima VM: Stopped -> Linux skipped` | The VM is stopped | `limactl start runshore-linux` |
| `<env> backend : FAIL go test - nothing changed` | A backend test failed on that machine; it keeps its old binary | Look at the test output above it, fix, then `bash tools/environments/runshore-rebuild-backend.sh` (`RUNSHORE_ONLY=linux` or `RUNSHORE_ONLY=windows`) |
| `<env> backend : FAIL after restart` | The service didn't serve the UI within 120 s | `bash tools/environments/runshore-win-stack-check.sh` (Windows), or `systemctl status runshore-stack` in the VM |
| `Windows laptop: NOT reachable` (summary: `SKIPPED (laptop not reachable)`) | The laptop is asleep or offline | Wake it, then re-run |

**Recovering a dropped edit:** it's in `logs/repo-sync/dropped-<time>/<path>` in that repo. These were byte-identical to `macos`, so normally nothing needs recovering.

---

## 6. Secrets: what must never be in git

Credentials are **per environment**. The client-app setup scripts create them locally, once, with random values (`openssl rand`, Python `secrets`). They must never be committed or synced.

**Guarded file names**, checked on the Mac by `repo-sync.sh` before every commit and push:
- `.env`, `secrets.env`, `wp-config.php`
- `*.pem`, `*.p12`, `*.pfx`, `id_rsa`, `id_ed25519`, `id_ecdsa`
- `credentials` / `.credentials(.json)`, `*.tfvars`, `*.kubeconfig`

**Documented exception:** `tools/client-apps/idurar/application/frontend/.env` contains URLs only and ships with IDURAR's own source.

**Ignored client-app credential files**, in a block at the **end** of `.gitignore`:

| File | Created by |
|---|---|
| `tools/client-apps/django/application/.env` | `django/setup/setup-django-postgres.sh` (DB and admin passwords, secret key) |
| `tools/client-apps/idurar/application/backend/.env` | `runshore_apps.sh setup idurar` (`DATABASE` URL with password, `JWT_SECRET`) |
| `tools/client-apps/wordpress/application/wp-config.php` | WordPress, then `wordpress/setup/setup-wordpress.sh` (DB password, auth keys and salts) |

**Why `.gitignore` needed this:** the `linux-k3s` block `!/tools/**` un-ignores everything under `tools/`. Anything secret inside `tools/` must therefore be re-ignored explicitly *after* that block. In `.gitignore` the last matching rule wins, so the credentials block sits at the very end. Note that `/tools/secure.sh` appears twice (lines ~330 and ~405), so placing rules "below `/tools/secure.sh`" is ambiguous. Always append at the end.

**History (21 Nov 2026):** these three files were committed in `c4770bb` (19 Nov) and reached GitHub with the first sync. The repository is **private**, so there was no public exposure. They were untracked the same day. The values still exist in git history on GitHub; rotate them if the repository is ever shared or made public.

**If the guard stops you**, run these on the Mac, in the Mac repo:
```bash
echo '/path/to/the/file' >> .gitignore      # appends at the END: last rule wins
git rm --cached path/to/the/file            # stop tracking it; the file stays on disk
git commit -m "Stop tracking <file>: local credentials"
bash tools/repo-sync.sh
```

**Known gap:** `setup-wordpress.sh` expects an existing `wp-config.php`. A brand-new clone no longer has one. Existing environments keep theirs. Making the setup create it from `wp-config-sample.php` is a separate follow-up change.

---

## 7. Logs

- Mac: `logs/repo-sync/repo-sync-<time>.log`. The full run, including the Linux and Windows output, is also copied to the clipboard.
- Linux and Windows: `logs/repo-sync/dropped-<time>/` holds copies of dropped edits, if there were any.
- `logs/` is git-ignored in all three repos.

---

## 8. Testing record

The tool was tested before first use on 21 Nov 2026, against a simulation: a stand-in hub, a Mac repo, a Linux repo one commit behind and a Windows repo with no `origin`, each holding the same uncommitted Vite edit as the real repos.

| Case | Result |
|---|---|
| First run | Mac commit pushed. Linux fast-forwarded. Windows got `origin`, was synced, and its branch was created on the hub. Identical edits dropped, with copies kept. |
| Re-run, nothing new | No changes (`before == after`) |
| Windows has real uncommitted work | Windows refused, its work kept, the other two synced |
| Linux has its own commit | Merged with a merge commit; Linux's commit kept |
| Conflict | Merge aborted. Linux back at its previous commit with no leftover changes. |
| Secrets tracked on the Mac | Stopped by the guard before commit or push; the files are listed |
| Mac untracks and ignores secrets | Linux and Windows keep their local copies (untracked); the allowed frontend `.env` stays tracked; re-run is a no-op |

Not testable in the simulation: Lima and SSH transports, and the GitHub deploy key. These are checked on the first real run.

---

## 9. What builds on this

- **Cloud ownership guard** (next): prevents one environment from destroying or redeploying an AWS, Azure or GCP deployment that another environment owns. It's built on the Mac first and delivered to Linux and Windows with this tool.
- **Mac/Linux port sharing**: only needed if the Mac and Lima stacks ever have to run at the same time. It would mean moving Lima to other host ports, plus CORS and proxy changes.
