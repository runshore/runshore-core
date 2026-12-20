# How the repositories are kept in sync: every git command, and why

*RunShore · written 12 December 2026 · for operators, learners and Ask AI*

This page explains the git commands that RunShore's sync scripts run to bring the code up to date on
every machine. They are not special: each one is an ordinary git command that you can run and inspect yourself.
The scripts only add checks around them, so that a mistake stops the run instead of losing work.

> `docs/repo-sync/README.md` describes an earlier setup (branch `main`, deploy keys on every machine,
> Linux and Windows pulling from GitHub). This page describes the setup used since 10 December 2026.

---

## 1. The picture

There are two repositories. Each one exists as several copies, and the copies must all hold the same commit.

### RunShore (`runshore/runshore-v2-containerd`, branch `work/containerd-runtime`)

| Copy | Where | Role |
|---|---|---|
| **GitHub** | `github.com/runshore/runshore-v2-containerd` | the shared record; the only copy the outside world sees |
| **Lima** | Linux VM `runshore-linux` on the Mac, `~/runshore-v2-containerd` | **commits are made here**: changes are applied, built and tested here first |
| **Mac** | `~/runshore-v2-containerd` | the only copy that can **push** to GitHub (it has the GitHub login) |
| **Windows** | laptop `runshore-laptop`, WSL distro `RunShore-Ubuntu-24.04`, `/root/runshore-v2-containerd` | runs a second RunShore; only ever **fast-forwards** |

### Customer site (`runshore/runshore-customer-app`, branch `work/native-wsl2-customer-environment`)

| Copy | Where | Role |
|---|---|---|
| **GitHub** | `github.com/runshore/runshore-customer-app` | the shared record |
| **Mac** | `~/runshore-customer-app` | **commits are made here, and pushed from here** |
| **Laptop** | WSL distro `RunShore-Customer-Ubuntu-24.04`, `~/runshore-customer-app` | the running customer site; only ever **fast-forwards** |

### Why it is shaped like this

- **Only the Mac can reach GitHub.** Lima and the laptop have no GitHub credentials, and putting the developer's
  credentials on them is not allowed. So commits travel between the machines as **git bundles**: single files
  that carry commits (section 3).
- **RunShore is committed in Lima** because that is where the code is built (`go build`, `npm run build`) and
  tested. What is committed is what was tested.
- **Nothing is ever merged, rebased, reset or force-pushed.** Every copy only moves **forward** to a commit that
  already contains everything it had (a *fast-forward*). If that is not possible, the run stops and nothing changes.

---

## 2. Five ideas you need

| Idea | In one line | Command that shows it |
|---|---|---|
| **Commit** | a saved snapshot of the files, named by a hash such as `c54c857` | `git log --oneline -5` |
| **Working tree / staged / untracked** | files as they are on disk / marked for the next commit / not known to git at all | `git status --short` (` M` changed, `M ` staged, `??` untracked) |
| **Remote-tracking branch** | this copy's memory of where GitHub's branch was | `git rev-parse origin/work/containerd-runtime` |
| **Fast-forward** | moving a branch to a newer commit that already contains it; nothing is combined, nothing is lost | `git merge --ff-only <commit>` |
| **Bundle** | a file holding commits, which another copy can fetch from as if it were a remote | `git bundle create`, `git bundle verify` |

**Ancestor test.** Before moving any copy, the scripts check that the copy's commit is an ancestor of the target,
that is, the target already contains it:

```bash
git merge-base --is-ancestor <old> <new> && echo "can fast-forward"
```

If the answer is no, the copy has commits the target lacks. A fast-forward would be impossible, and the script stops.

---

## 3. Bundles: carrying commits without GitHub

A bundle lets a machine with no GitHub access receive commits:

```bash
# on the machine that HAS the commits: only the ones the other copy is missing
git bundle create /tmp/x.bundle work/containerd-runtime ^6649edc   # ^6649edc = "leave out 6649edc and older"

# copy the file across (limactl, scp ...), then on the receiving machine:
git bundle verify /tmp/x.bundle                       # is it complete, and does this copy have its prerequisites?
git fetch /tmp/x.bundle work/containerd-runtime        # bring the commits in; NO file on disk changes yet
git merge --ff-only c54c857                            # now move the branch forward; files are updated
```

`git fetch` and `git merge` are two separate steps on purpose. The fetch is harmless: it only adds commits to
git's store. That gives the script a moment to check things before the merge changes any file.

For transfers to Windows, the scripts also compare a SHA-256 checksum on both sides
(`shasum -a 256` on the Mac, `sha256sum` in WSL). The bundle that arrives must be the one that was sent.

---

## 4. Walk-through: the RunShore sync of 12 December

Script: `tools/ui/runshore-v2-commit-sync-20261212.sh`, run on the Mac. Before the run, all four copies were on
`6649edc`. The day's changes had been made and tested in Lima, but not yet committed.

### Step 0: where is everything? (read-only)

```bash
git fetch origin                                     # Mac: learn GitHub's latest commit (downloads, changes no file)
git rev-parse HEAD                                   # Mac's commit
git rev-parse origin/work/containerd-runtime         # GitHub's commit, as just fetched
git -C ~/runshore-v2-containerd rev-parse HEAD       # (in Lima) Lima's commit
git status --short                                   # (in Lima) what is changed but not committed
```

The run continues only if the Mac and GitHub agree. Otherwise someone has pushed from elsewhere, and that must
be looked at first.

### Step 1: Lima catches up (skipped this time: already on `6649edc`)

When Lima is behind, the Mac sends it the missing commits by bundle (section 3), and Lima fast-forwards.
If Lima has local edits to a file the update would change, they are compared with the incoming version. Identical
edits are accepted; any difference stops the run.

### Step 2: commit in Lima, named files only

```bash
git add -- platform/lib/forward_unit.sh observability/pmm/deploy/kubernetes/web_access.sh ...
git -c user.name="RunShore" -c user.email="linick@runshore.co.uk" \
    commit -m "Open PMM and Splunk: ..." -- platform/lib/forward_unit.sh observability/... ...
```

- **`git add -A` is never used.** It would sweep in every changed file, including unrelated work in progress.
  The script lists the files, shows you the list, and commits only those after you type `y`.
- **`commit ... -- <files>`** commits only the named paths, even if other files are already staged. That is why
  the staged deletion of `27017` was not pulled into this commit by accident.
- **`-c user.name=... -c user.email=...`** sets the author for this one commit only. The machine's git settings
  are not changed.

Result: two commits in Lima, `5222b0d` (the code) and `c54c857` (the scripts).

### Step 3: the Mac fast-forwards to Lima, then pushes

```bash
# in Lima: bundle only the new commits
git bundle create /tmp/rs-c2.bundle work/containerd-runtime ^6649edc
# Mac: copy it over (limactl shell runshore-linux -- cat /tmp/rs-c2.bundle > logs/ui/...bundle), then
git bundle verify logs/ui/rs-catchup-commits-....bundle
git checkout -- tools/ui/runshore-v2-windows-sync-bundle-20261211.sh   # after a backup copy: see below
git fetch logs/ui/rs-catchup-commits-....bundle work/containerd-runtime
git merge --ff-only c54c857
git push origin work/containerd-runtime                                 # asks first
# in Lima: record that GitHub now has it, so Lima's view of origin is correct
git update-ref refs/remotes/origin/work/containerd-runtime c54c857
```

**Why the `git checkout --`?** The Mac had its own edited copy of a script that the new commit also contained.
Git refuses to fast-forward over a file with local edits, *even if the edits match the commit exactly*. So the script:

1. copies the Mac's version to `logs/lima-catchup-<time>/` (a backup);
2. puts the committed version back (`git checkout -- <file>`);
3. fast-forwards;
4. compares the backup with the new committed file. Here they were identical, so nothing was lost.

The same applies to **untracked** files with the name of a file in the incoming commit: git will not overwrite them.
Those are **moved** aside (not deleted) and compared after the fast-forward.

### Step 4: Windows fast-forwards by bundle

```bash
# read-only check: why Windows cannot use GitHub itself
git ls-remote origin refs/heads/work/containerd-runtime   # (in WSL) fails: "Please make sure you have the correct access rights"

# Mac
git bundle create rs-win.bundle work/containerd-runtime ^6649edc
shasum -a 256 rs-win.bundle
scp rs-win.bundle runshore-laptop:rs-win.bundle             # lands in the Windows profile folder, C:\Users\<you>

# WSL (RunShore-Ubuntu-24.04), reading that file through /mnt/c via wslpath
sha256sum /mnt/c/Users/<you>/rs-win.bundle                  # must equal the Mac's
git bundle verify /mnt/c/Users/<you>/rs-win.bundle
git fetch /mnt/c/Users/<you>/rs-win.bundle work/containerd-runtime
git merge --ff-only c54c857
git update-ref refs/remotes/origin/work/containerd-runtime c54c857
```

The "access rights" failure is expected: Windows has no GitHub key, so the bundle route is used.
The check is still run, so that if a key is ever added, the script reports it.

### Step 5: not git, but part of being "up to date"

New code on disk is not yet running code. The Go backend is compiled, so Windows' RunShore needed:

```bash
go build -o database-assessment-platform.new .        # (in WSL) build beside the running binary
cp -p database-assessment-platform database-assessment-platform.bak-<time>   # keep the old one
mv database-assessment-platform.new database-assessment-platform
systemctl restart runshore-stack
```

Shell scripts and the web UI (served by Vite in development mode) pick up changes without a rebuild.

**End state:** GitHub, Mac, Lima and Windows all on `c54c857`.

---

## 5. Walk-through: the customer site

### Commit and push from the Mac

Script: `tools/ui/runshore-v2-customer-app-commit-20261211.sh`, run on the Mac.

```bash
git diff --cached --quiet                                    # stop if anything is already staged (it is not ours)
git diff --name-only -- <listed paths>                       # changed tracked files
git ls-files --others --exclude-standard -- <listed paths>   # new files, respecting .gitignore
# secret scan of exactly those files: reports file:line only, never the value
git add --pathspec-from-file=<list>                          # exactly the reviewed files
git commit -m "Customer site: per-platform ports file ..."   # as the Mac's own git identity
git push origin work/native-wsl2-customer-environment        # asks first
```

Result on 12 December: `c0d92ec`, 3 files, on the Mac and GitHub.

### The laptop catches up

Script: `tools/ui/runshore-v2-customer-laptop-catchup-20261211.sh`, run on the Mac. It works only in
`RunShore-Customer-Ubuntu-24.04`, as the clone's owner.

```bash
# Mac
git merge-base --is-ancestor <laptop commit> c0d92ec           # laptop must be behind, not diverged
git bundle create rs-cust.bundle work/native-wsl2-customer-environment ^<laptop commit>
scp rs-cust.bundle runshore-laptop:rs-cust.bundle

# laptop (customer distro)
sha256sum <bundle>; git bundle verify <bundle>
git fetch <bundle> work/native-wsl2-customer-environment:refs/remotes/origin/work/native-wsl2-customer-environment
git diff --name-only <laptop commit> c0d92ec                   # every file the update will write
git hash-object <each of those files on disk>                  # its fingerprint as it is now
git rev-parse c0d92ec:<file>                                   # its fingerprint in the commit
#   all equal  -> move the local copies to logs/catchup-moved-<time>/, then:
git merge --ff-only c0d92ec
#   any differ -> stop; nothing moved, nothing changed
```

`git hash-object` is the key check. It computes the same fingerprint git would store for the file. If the file on
disk has the same fingerprint as the file in the commit, the two are byte-for-byte identical, so moving the local
copy aside loses nothing. The running apps are not restarted, because their files do not change.

---

## 6. Commands the scripts never run, and why

| Never run | Why |
|---|---|
| `git reset --hard`, `git clean` | discard work on disk with no copy kept |
| `git stash` (automatic) | hides changes where they are easily forgotten; a later `stash pop` can conflict |
| `git checkout -- <file>` **without a backup first** | throws away local edits |
| `git push --force` | rewrites GitHub's history; other copies would then have diverged |
| `git merge` without `--ff-only`, `git rebase` | creates new combined commits that were never tested as such |
| `git add -A` / `git add .` | commits files nobody reviewed (work in progress, secrets) |
| copying GitHub credentials to Lima or the laptop | the reason bundles exist |

---

## 7. Check it yourself (read-only)

These change nothing; each line says where to run it.

```bash
# Mac, RunShore
cd ~/runshore-v2-containerd && git fetch origin && git log --oneline -1 && git rev-parse --short origin/work/containerd-runtime

# Mac -> Lima
limactl shell runshore-linux -- git -C ~/runshore-v2-containerd log --oneline -1

# Mac -> Windows RunShore distro
ssh runshore-laptop "wsl.exe -d RunShore-Ubuntu-24.04 -u root -- git -C /root/runshore-v2-containerd log --oneline -1"

# Mac, customer site, and the laptop's customer copy
cd ~/runshore-customer-app && git log --oneline -1
ssh runshore-laptop "wsl.exe -d RunShore-Customer-Ubuntu-24.04 -- git -C ~/runshore-customer-app log --oneline -1"
```

All the RunShore lines should show the same hash, and both customer-site lines should show the same hash.

---

## 8. Messages you will meet

| Message | What it means | What the scripts do |
|---|---|---|
| `Please make sure you have the correct access rights` | this copy cannot sign in to GitHub | expected on Lima and Windows: use a bundle |
| `Not possible to fast-forward, aborting` | this copy has commits the target lacks (diverged) | stop; a person decides |
| `untracked working tree files would be overwritten by merge` | a file not known to git has the name of an incoming file | compare with `git hash-object`; move aside only if identical |
| `Your local changes to the following files would be overwritten` | a tracked file has edits | back it up, compare, restore the committed copy only if identical |
| `The bundle requires this ref` (from `git bundle verify`) | the bundle was cut from a commit this copy does not have | make the bundle from the receiving copy's actual commit |

---

## 9. Questions to test yourself

1. Why is `git fetch` safe to run at any time, but `git merge` is not?
2. Lima made the commit, but the Mac pushed it. How did the commit get from Lima to the Mac?
3. Why does `git commit -- <files>` matter when other files are already staged?
4. Two files have the same `git hash-object` output. What does that tell you?
5. Windows' `git ls-remote origin` fails. Is RunShore on Windows out of date because of it?

Answers:

1. Fetch only adds commits to git's store; merge changes files on disk.
2. By a bundle, created in Lima, copied with `limactl`, fetched on the Mac, then fast-forwarded.
3. It commits only the named paths and leaves the rest staged.
4. Their contents are byte-for-byte identical.
5. No. It is updated by bundle from the Mac; the failure only shows that Windows cannot sign in to GitHub.
