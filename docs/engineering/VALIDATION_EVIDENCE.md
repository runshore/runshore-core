# Validation evidence

Written 2026-12-25 at commit `52531f45`. For `runshore-core`.

This document records the tests that were actually run, what they showed, and what is still not proven.
**A passing run is evidence for the checks listed, not proof that the platform works end to end or is free of
vulnerabilities.** No secret values appear here; files are named, never their contents.

Status labels: COMPLETE (verified by evidence), IN PROGRESS, BLOCKED, NOT STARTED, NEEDS VERIFICATION
(believed done, not yet proven), NOT RUN (a check that exists but was not run).

The Lima run reports are saved on the Lima VM in `~/runshore-core/logs/validation/`. That folder is
git-ignored, so the reports are not in this repository; the numbers below were copied from them.

## Summary

| Area | Result | Status |
|---|---|---|
| Mac: code verification | 41 PASS, 0 FAIL, 2 NOT RUN at `cf24c74d` | COMPLETE |
| Lima: clone matches GitHub | HEAD equals `origin/main` at `52531f45`; working tree clean | COMPLETE |
| Lima: code tests on Linux | 42 PASS, 0 FAIL, 2 NOT RUN; no syntax error in 824 shell scripts | COMPLETE |
| Lima: live stack runs from the new repo | UI, proxy and API processes run from `~/runshore-core`; UI and API answer | COMPLETE |
| Lima: boot service starts the new repo | Verified after a VM restart on 2026-12-25 | COMPLETE |
| Lima: TEI port-forward stopped by `manage-stack.sh stop` | Stopped on Lima; port 18080 free afterwards | COMPLETE |
| Helm installer (SEC-001) on a real host | Installed at the pinned 3.22.1 on a clean host, installer exit code 0; no checksum line appears in the install log, and none is expected: `dl_verify` in `scripts/install/install_prereqs_linux.sh` prints only on a mismatch (and then installs nothing), so a clean install means the check passed. This is read from the code and the exit code, not from a logged line (search of the log on 2026-12-30 returned no lines) | COMPLETE (checksum passed by the installer's design; see note) |
| Clean Ubuntu 24.04 host (new Lima VM): clone, prerequisite install, setup, `validate` | `validate` RESULT: PASS (0 failures, 0 warnings) at `817fa03d` | COMPLETE, see section 7 |
| Logins to a real database from the new stack (PostgreSQL) | Cluster healthy; superuser and application logins pass | COMPLETE for PostgreSQL, see section 7 |
| Logins to MySQL, MongoDB | Not deployed on the new VM | NOT RUN |
| Release package build and `test_release.sh` (dry run on a throwaway tag, Mac) | 15 PASS, 0 FAIL, 3 WARN at `f68efd32` | COMPLETE for the dry run; see section 6 |
| `install_test.sh` (installs the packaged copy on a host) | Not run | NOT RUN |
| shellcheck | Not installed | NOT RUN |
| Cloud accounts (AWS, Azure, GCP) | Outside these tests | NOT RUN |
| Windows laptop (WSL): update and `validate` | PASS at `8cff1da4`, 0 failures, 1 warning (6 GB memory); see section 7 | COMPLETE for validate |
| Ask AI meaning index rebuilt with the real model | 355 chunks, rebuild is a no-op, verified; live use not tested; see section 7 | COMPLETE for the build |

## 1. Mac verification history

The read-only verify script runs the Go build and AI tests, the frontend lint, build and node tests, the Python
tests, `bash -n` on every shell script, and every shell test. Cluster and cloud tools are stubbed, so no test can
touch a cluster or a cloud account.

| Commit | PASS | FAIL | NOT RUN | Shell syntax errors | Note |
|---|---|---|---|---|---|
| `1304f4bd` | 40 | 5 | 2 | 1 | Stale tests, `check_cli.sh` unclosed group |
| `b57b0c7e` | 40 | 1 | 2 | 0 | Cloud-resources test timed out |
| `cf24c74d` | 41 | 0 | 2 | 0 | Test given a fast `python3`; fixed |

The two NOT RUN tests are `scripts/release/install_test.sh` and `scripts/release/test_release.sh`. Both need a
built release tarball.

## 2. Lima: what was done and what proves it

| Step | Evidence | Status |
|---|---|---|
| Fresh clone from GitHub into a new folder | Clone at `0078a319`, branch `main`, 193 commits, tree clean, HEAD equal to `origin/main` | COMPLETE |
| Old stack stopped, ports freed | `manage-stack.sh stop` in the old repo; ports 5173, 9999, 8080 then 18080 confirmed free | COMPLETE |
| Fast-forward to `52531f45` | `git merge --ff-only`; two files changed; HEAD equal to `origin/main` | COMPLETE |
| Private local files carried over | 18 files copied and each checked identical to the old copy; 1 already present; none missing in the old repo; none skipped | COMPLETE |
| `setup/setup.sh` run | Every `.env` reported as kept; prerequisites reported as installed; wizard ended cleanly | COMPLETE |
| Boot service repointed | Unit now starts and stops from `~/runshore-core`; old unit backed up under `~/runshore-core/logs/backups/` | COMPLETE |
| Full test (live health plus code tests) | 20 PASS, 0 FAIL, 0 NOT RUN; `git status` empty before and after | COMPLETE |
| Restart of the VM | Live health re-run: 19 PASS, 0 FAIL (code tests skipped by design); ports held by processes from the new repo; process ids reset | COMPLETE |

Live health covers: HEAD equals `origin/main`, tree clean, the boot service names the new repo and is enabled,
ports 5173, 9999 and 8080 are held by processes whose working folder is in the new repo, the UI and API answer
HTTP 200 and the proxy answers, nothing runs from the old repo, no leftover `kubectl port-forward`, the k3s node
is Ready and every pod is Running or Completed, every `*.env.example` has its `.env`, secret files are owner-only,
and the RAG index is present.

## 3. Findings from this work

| ID | Finding | Outcome | Status |
|---|---|---|---|
| V-1 | `setup/env_files.sh` creates a missing `.env` with new random passwords for RunShore-owned databases. A fresh clone has none of the git-ignored `.env` files, so setup would have generated passwords that do not match databases already built from the old repo. | Prevented: the private files were copied from the old repo before setup ran, and setup then kept them all. Whether the new stack logs in to a running database was not tested (no database pods at the time). | Mitigated; NEEDS VERIFICATION with real databases |
| V-2 | The existing boot service `runshore-stack.service` pointed at the old repo, so a reboot would have started the old stack. | Unit repointed with `runshore_service_linux.sh install --no-start`; confirmed after a restart. | COMPLETE |
| V-3 | A RAG index build leaves a `kubectl port-forward` to `svc/tei-embeddings` on port 18080, kept after the pod is scaled down. | `manage-stack.sh stop` and `reset` now stop that one port-forward, matched by executable and target. PMM and Splunk Web port-forwards are managed elsewhere and are listed, not stopped. New test `scripts/maintenance/manage_stack_portforward_test.sh` passes on the Mac and runs in the Lima suite. | COMPLETE |
| V-4 | `.gitignore` ignores every `runtime/` folder, so a new file there is silently untracked; `git add` of a path inside it is refused. | New test placed in `scripts/maintenance/`; `git add -u` used for the tracked file. `.gitignore` unchanged. | COMPLETE |
| V-5 | Two untracked files named `200` and `404` appeared once in the Lima repo root after the first full test run. They were deleted before their contents or times were read. | Not reproduced: the live checks alone, a second full run and a run after the restart all left the tree clean. No test in the repository was found that writes such files. Cause unknown. | Unexplained one-off |

While the test scripts were being built, several faults in the scripts themselves were found and fixed before
the evidence runs: an HTTP check that printed `000000` and so passed when it should fail, a verify step that
reported "0 failures" when it ran no tests, the permissions check flagging a tracked `*.example` template, and
an interactive terminal left in the old folder being counted as a running process.

## 4. Open

- **Helm installer (SEC-001):** the installer ran on a clean host (section 7) and installed Helm at the pinned version
  3.22.1 (installer exit code 0; it stops on a checksum mismatch). The earlier mock-server test and this real install
  agree. Reading the saved installer log for the checksum line is still to do.
- **Databases:** PostgreSQL is deployed and checked on the new VM (section 7). MySQL, MongoDB, the monitoring
  registrations and the other flows were not exercised.
- **Release tarball tests:** `test_release.sh` was run on a dry-run tarball (section 6). `install_test.sh` is NOT RUN.
- **shellcheck** is not installed; installing it is the owner's decision.
- **Cloud accounts and Windows:** not part of these tests. The Windows `.ps1` installer is unverified.
- **TEI pod:** it is running on Lima (it restarts with k3s). Scaling it to 0 is the owner's decision.

## 5. Test tooling

The scripts used for these runs (the verify script, the Lima clone, update, carry-over and full-test scripts)
currently live in `~/Downloads` on the Mac and are not in this repository. Moving the reusable ones into
`tools/`, as the engineering standard expects, is NOT STARTED.

## 6. Release package dry run (2026-12-26)

Run on the Mac with `package_release.sh` then `test_release.sh`, from a throwaway local clone with a throwaway tag
`v0.0.1-dryrun`. The real repository got no tag; nothing was pushed. The tarball is 48 MB, with 6,501 files staged
and 6,462 compared with the tag. Result at `f68efd32`: **15 PASS, 0 FAIL, 3 WARN**. The saved log is on the Mac
(`logs/validation/release-dryrun-20261226T154638Z.txt`, git-ignored).

What passed: checksum; one unpacked folder; manifest version; no personal notes; the Ask AI knowledge bundle matches
the reviewed list; no secrets, licences, state or `node_modules`; the credential scan; the Ask AI corpus boundary check
(6 accepted hit groups unchanged); the personal email scrub; package contents identical to the tag; symlinks; all 810
shell scripts pass `bash -n`; every settings file a script sources is in the package or has an example; setup (vet,
tests, build); backend build; frontend `npm ci` and build; proxy `npm ci`.

Three problems were found on the way and fixed in the release tooling (five local commits, `f9154edb`, `37f17900`,
`01668497`, `1aff0ab4`, `f68efd32`):

| Finding | Cause | Fix |
|---|---|---|
| Package refused to build | A developer patch bundle, `tools/ui/payload/inhouse-v3a.tgz`, is committed, and `.tgz` files are forbidden | The 110 files in `tools/ui/payload` are left out of the package and skipped in the comparison. They stay in git |
| Credential scan flagged `ui/backend/ai/safety_test.go` | Redaction test fixtures: Amazon's documented example key, an alphabet-order token and one sample key block | The scan accepts those exact values in that one file only. Any other secret there, or the same value elsewhere, is still reported. The first version of this fix put the values in the script as plain text and the scan flagged the script; they are now written in two pieces |
| `test_release.sh` reported 31 files as missing and extra | Test bug. Git prints non-ASCII names as escape codes, and macOS stores accented names decomposed while git keeps them composed | The test lists names with `core.quotepath=false` and compares them as Unicode NFC. No real mismatch existed |

Warnings still open:

- `CHANGELOG has no 0.0.1-dryrun section`: expected for a dry run. A real release adds its section.
- 12 files name the Mac home folder: eleven developer tools under `tools/` and `tools/ui`, `docs/reference/runshore_author_guide.html`, plus `test_release.sh`, which matches its own search string. Whether the tools stay in the consumer package is the owner's decision.
- `inventory/runtime.env` and `observability/newrelic/deploy/kubernetes/runtime.env` are sourced by scripts but exist nowhere in the repository. The first is read from `${RUNTIME_ROOT}/inventory/`, so it is probably created at run time. NEEDS VERIFICATION.

Not proven by this run: the package was not installed or started (`install_test.sh` is NOT RUN); the tag was a dry-run
name, not a release, so the version, changelog and release notes are unchanged; no vector index was built
(`RAG_EMBED_URL` unset), so the package searches by keyword only; the run says nothing about Linux hosts, Windows,
databases or clouds. The test's own closing line ("good to hand over") is about the checks listed here, not about
installation.

## 7. Clean-host install on a new Lima VM (2026-12-26 to 2026-12-30)

Host: Lima VM `runshore-linux2` (Lima 2.3.0, vz, x86_64), Ubuntu 24.04.5, 8 CPUs, 16 GB, 80 GB disk (67 GB free after
install). It was created without the project's tools; the check before the install listed 14 required tools as
missing, which is what a clean host should show. The earlier VM `runshore-linux` was stopped (not deleted) and its
unique data was copied to the Mac and checksum-verified first (git bundle of the old dev repo with its 48 unpushed
commits, evidence reports, work copies and the SAP ASE media). The Mac backup folder holds credentials and stays out of git.

| Step | Result | Status |
|---|---|---|
| `git clone -b main` over SSH with a new read-only deploy key | HEAD `817fa03d`, equal to the Mac's `origin/main` | COMPLETE |
| `install_prereqs_linux.sh` (default profile) | Exit code 0. Go 1.27.1, Node 24.11.0, npm 11.6.1, k3s 1.37.4 (active), kubectl 1.38.0, Helm 3.22.1, Terraform 1.17.3, AWS CLI 2.44.8, Azure CLI 2.94.1, gcloud 596.0.2, Maven, PHP 8.3, ripgrep, Java 25 | COMPLETE |
| `check_prereqs.sh` | "All required tools are present" | COMPLETE |
| `setup/setup.sh` | Created the settings files, built and started the platform, installed the database clients, installed `runshore-stack.service`. All credential screens were left empty (no New Relic, Splunk or Ask AI keys), so those paths are untested | COMPLETE for setup; credential paths NOT RUN |
| `linux_host.sh validate` | RESULT: PASS (failures 0, warnings 0): OS, CPUs, memory, disk, systemd, tools, k3s node Ready, service enabled and active, UI :5173, proxy :9999 and backend :8080 all HTTP 200 | COMPLETE |
| UI in the Mac browser | Loaded at `localhost:5173` (screenshots); host chip showed Linux VM, branch `main` | COMPLETE |
| PostgreSQL deploy from the UI (Demo, Kubernetes) | CloudNativePG cluster `platform-postgres`: 3 of 3 instances ready, "Cluster in healthy state", PostgreSQL 17.11, 20 Gi volume each, a MinIO pod and an S3 backup credentials secret present | COMPLETE |
| PostgreSQL logins (2026-12-30) | Superuser login passes (primary, not in recovery). `appuser` logs in over TCP to `appdb` through the `-rw` service | COMPLETE |
| Recovery and PITR assessment (UI) | Started 01:38:06, finished 01:42:13 UTC on 2026-12-30, 4m09s, "Status: success": baseline seeded, a backup was triggered, a point-in-time clone built and then removed (only `platform-postgres` left). Read from the activity feed on screen; the full log was not saved | COMPLETE (feed), log not saved |
| Ask AI meaning (vector) index rebuilt (2026-12-30, `8cff1da4`) | TEI pod started, index built with `BAAI/bge-small-en-v1.5`: 355 chunks, 355 embedded, 384 dimensions, 2,056,959 bytes; second build embedded 0 and left the file identical; verified against the shipped corpus; TEI scaled back to 0. The index is git-ignored. `go test -count=1 ./ai/...` passed on the same host and commit before the rebuild. Whether the running Ask AI loads the new index without a restart, and the answer quality with the new documents, were not tested | COMPLETE for the build and verification; live use NOT RUN |
| Windows laptop (WSL `RunShore-Ubuntu-24.04`), updated to `8cff1da4`, `linux_host.sh validate` | RESULT: PASS (failures 0, warnings 1: memory 6 GB, 8 GB or more recommended). The laptop has not deployed a database | COMPLETE for validate; deploys NOT RUN |

Findings from this work:

| Finding | Detail | Action |
|---|---|---|
| The prerequisite installer needs an interactive terminal | `install_prereqs_linux.sh` stops with "No interactive terminal is available for sudo authentication" when run through a pipe. This is deliberate | Kept. Scripts that drive a VM must hand it a real terminal. Automated installs would need a documented non-interactive option, a decision for the owner |
| "Run assessment" button on Assess for demo databases | The backend answers 409 ("arrive in the next step") for demo databases, so the button could only fail. The Customer and Inhouse workspaces use it and are unchanged | Fixed in `72433dcc` (button hidden for demo databases only); lint and build pass on the VM and Mac |
| Barman Cloud native backup method is deprecated | The assessment feed printed a warning that the `barmanObjectStore` method will be removed in CloudNativePG 1.28.0 and the plugin should be used. Read from the code on 2026-12-30: the native `barmanObjectStore` setting is in line 47 of all four cluster templates in `db-platform/postgres/manifests/cnpg/` (`cluster.yaml.tpl` and the `.azure`, `.gcp` and `.minio` templates) and in the `externalClusters` block of the PITR clone scripts under `db-platform/postgres/pitr/kubernetes/`. Which of these printed the warning was not captured (log not saved) | Open. The Barman plugin is already installed by `deploy_barman_cloud_plugin.sh`; the operator is pinned to chart 0.29.2 (CloudNativePG 1.30.2), where this still works. Moving backups to the plugin is not started and must happen before the pin moves past the 1.31 line. The removal version differs between notes in the scripts (1.28.0 in the warning, 1.31.0 and 1.32.0 in script comments): NEEDS VERIFICATION against the CloudNativePG release notes |
| Frontend build warning | One chunk is 585 kB, over the 500 kB advisory limit | Low. Not changed |
| Pods restarted once, 26 minutes before the check | The cluster returned to healthy by itself; cause not examined (the Mac may have slept) | Low. Noted only |

Not proven by this run: installation from a packaged release tarball or `install_test.sh` (NOT RUN); MySQL and MongoDB
deployments; the monitoring tool registrations (PMM was not examined); Ask AI; New Relic and Splunk; cloud accounts;
Windows; shellcheck. The result covers one host type (Ubuntu 24.04 on Lima, x86_64) and says nothing about others.
