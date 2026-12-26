# Security remediation register

Written 2026-12-25 at commit `cf24c74d`. For `runshore-core`.

This register lists security findings with severity, exploitability, remediation, validation evidence and
residual risk. **It does not claim the platform is free of vulnerabilities.** Severities are a first assessment
and need the owner's review. No secret values appear here; where a value matters it is described, not shown.

Status labels: COMPLETE (done and verified), IN PROGRESS, BLOCKED, NOT STARTED, NEEDS VERIFICATION
(believed done, not yet proven). A finding can have a code status and a separate owner action.

## Summary

| ID | Finding | Severity | Status |
|---|---|---|---|
| SEC-001 | Helm installed by piping a moving-branch script into a root shell | Medium | Code fixed; real install NEEDS VERIFICATION |
| SEC-002 | Literal password in `validate_connectivity.sh` | Low | Code fixed; owner action open |
| SEC-003 | Credential pattern scan of the current tree | Info | NEEDS VERIFICATION (pattern scan only) |
| SEC-004 | Git history never scanned for secrets | Low (after triage) | Scanned and triaged; 1 low finding tracked as SEC-017; scan is a pattern search only |
| SEC-005 | Tracked `.env` in the IDURAR demo app | Info | COMPLETE (assessed, no change) |
| SEC-006 | Sybase, SQL Server and CloudWatch removed from `main` | Info | COMPLETE |
| SEC-007 | k3s installer script is not pinned or checksummed | Low to Medium | NOT STARTED |
| SEC-008 | AWS CLI installer downloaded to a fixed `/tmp` path and run as root, unverified | Medium | Fixed; real signature verified; full install NEEDS VERIFICATION |
| SEC-009 | Vendor apt repository keys fetched without fingerprint check | Low | NOT STARTED |
| SEC-010 | k3s secrets not encrypted at rest on the Lima VM | Medium | NEEDS VERIFICATION |
| SEC-011 | Secret values passed with `--from-literal` (about 100 uses) | Medium | NEEDS VERIFICATION |
| SEC-012 | `fetch_kubeconfig.sh` flagged for review | Unknown | NOT STARTED |
| SEC-013 | Third-party code and binaries kept in the repository | Unknown | NEEDS VERIFICATION |
| SEC-014 | Backend security tests are not part of the verification run | Process gap | NEEDS VERIFICATION |
| SEC-015 | TLS has not been assessed per trust boundary | Unknown | NOT STARTED |
| SEC-016 | MongoDB Database Tools `.deb` downloaded to a fixed `/tmp` path and installed as root, unverified | Medium | Fixed; real signature verified; full install NEEDS VERIFICATION |
| SEC-017 | Literal monitoring-user password in the New Relic MySQL and PostgreSQL configs, in history since `215d4e92` | Low | NOT STARTED |

## Findings

### SEC-001: Helm installed by piping a moving-branch script into a root shell
- **Where:** `scripts/install/install_prereqs_linux.sh`, function `i_helm`.
- **Severity:** Medium (supply chain, runs as root).
- **Exploitability:** needs a compromise of the upstream branch or of the network path. Not exploitable from the repository alone.
- **Remediation:** pinned version (`RUNSHORE_HELM_VERSION` in `versions.env`, override `HELM_VERSION`); the release is downloaded to a private temp folder, checked against the SHA-256 Helm publishes, then installed to `/usr/local/bin/helm`. Commit `15d4fe4f`.
- **Validation evidence:** `bash -n` passes; the installer manifest test and the uninstaller safety test give the same result before and after; the function was exercised against a fake download server (a good download installs; a wrong checksum, a missing checksum file and a malformed version all stop before anything is installed).
- **Not verified:** a real install on Linux; that the checksum file exists at the URL the function uses.
- **Residual risk:** the checksum comes from the same host as the tarball, so it protects against corrupt or partial downloads, not against a compromise of that host.
- **Status:** code COMPLETE; real install NEEDS VERIFICATION (run once on the Lima VM or WSL).

### SEC-002: Literal password in `validate_connectivity.sh`
- **Where:** `db-platform/postgres/validation/validate_connectivity.sh`, line 8 (a `psql` example for a test pod).
- **Severity:** Low. The value is placeholder-shaped; it was not assessed as a live credential and is not recorded here.
- **Exploitability:** anyone who can read the repository could read it; it matters only if it was ever a real password or is reused.
- **Remediation:** the line now reads the password from the environment and refuses to run without it. Commit `cf379704`.
- **Validation evidence:** `bash -n` passes; no literal `PGPASSWORD` assignment remains in the file.
- **Residual risk:** the old value is still in git history (history was not rewritten).
- **Owner action (open):** confirm the value was never real, or rotate it.
- **Status:** code COMPLETE; owner action open.

### SEC-003: Credential pattern scan of the current tree
- **Scope:** tracked files except `docs/` and `knowledge/`. Patterns: cloud access keys, private key headers, common token prefixes, and quoted values assigned to names such as password, secret, token and api key.
- **Result:** 39 files matched. The non-vendored matches were inspected with values masked. They were Kubernetes secret names, test values, `.example` files and one literal (SEC-002). The rest is vendored third-party code. No real-looking credential was found.
- **Limits:** this is a pattern scan, not a dedicated secrets scanner; it can miss secrets. History was not scanned in this pass.
- **Severity:** Info.
- **Status:** NEEDS VERIFICATION. Next step: run a dedicated secrets scanner over the full history (installing one is the owner's decision).

### SEC-004: Git history never scanned for secrets
- **Context:** the first RunShore 2 commit `215d4e92` was copied from RunShore 1. An earlier pattern scan flagged 12 possible secrets in it. The repository was public until the owner made it private on 2026-12-26; how long it was public is unknown.
- **Scan (2026-12-26, gitleaks 8.30.1, HEAD `8c57274f`):** 196 commits, about 220 MB, full history, matches redacted. 28 findings in 14 files: 24 generic-api-key, 2 linkedin-client-secret, 1 private-key, 1 curl-auth-header. The redacted report is `logs/validation/gitleaks-20261226T143005Z.json` on the Mac (git-ignored).
- **Triage:** 24 findings are false positives: the three public GPG fingerprint pins in `versions.env`; redaction test fixtures (a sample private-key block and a fake bearer token in `ui/backend/ai/safety_test.go`; obviously fake keys and tokens in five Go test files); example text in two third-party WordPress files (each seen in two copies); and a Kubernetes Secret name in `tools/splunk.sh`. The other 4 findings are one literal password, tracked as SEC-017.
- **Severity:** Low after triage. No AWS key IDs, GitHub tokens, Anthropic keys or real private keys were found by gitleaks or by the earlier pattern search.
- **Not checked:** gitleaks is a pattern scanner. It can miss secrets in formats it has no rule for, in binary files, or in untracked history on other machines. Dependency and image secrets were not scanned. Absence of findings is not proof that no secret exists.
- **Residual risk:** history was public for an unknown period and was not rewritten, so anything real that was ever committed must be treated as exposed.
- **Status:** scan and triage COMPLETE; the pattern-scan limits above remain.

### SEC-005: Tracked `.env` in the IDURAR demo app
- **Where:** `apps/idurar/application/frontend/.env`.
- **Content (names only):** `VITE_FILE_BASE_URL`, `VITE_BACKEND_SERVER`, `PROD`. Values are addresses and a flag. No secret seen.
- **Severity:** Info. **Remediation:** none needed. **Status:** COMPLETE (assessed, no change).

### SEC-006: Sybase, SQL Server and CloudWatch removed from `main`
- **Effect:** fewer installers, images, credential paths and cloud integrations in the supported product. This is a reduction in exposure, not a fix to a vulnerability.
- **Evidence:** removal commits are listed in `DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md`; the verification run is clean for the checks it covers.
- **Residual risk:** the removed code lives on in the preserved branches and tag and is not maintained.
- **Status:** COMPLETE.

### SEC-007: k3s installer script is not pinned or checksummed
- **Where:** `i_k3s` in `install_prereqs_linux.sh`. The script from `get.k3s.io` is fetched into a private folder, checked to be a shell script, then run as root. That script verifies the k3s binary against the vendor's published checksums.
- **Severity:** Low to Medium. **Exploitability:** needs a compromise of the vendor site or the network path.
- **Proposed remediation:** pin `K3S_VERSION` and verify the install script's checksum before running it.
- **Status:** NOT STARTED.

### SEC-008: AWS CLI installer downloaded to a fixed `/tmp` path and run as root
- **Where:** `i_aws` in `install_prereqs_linux.sh` (downloads to `/tmp/awscli.zip`, extracts to `/tmp/aws`, runs the installer with sudo, no verification).
- **Severity:** Medium. **Exploitability:** on a shared host, another local user could replace the files at the predictable path before they run; a network attacker could alter the download.
- **Remediation:** `i_aws` now downloads the package and its signature into a private temp folder, imports the AWS CLI team public key from `scripts/install/keys/awscli-team-public-key.asc`, requires its fingerprint to equal the pin `RUNSHORE_AWSCLI_KEY_FPR` in `versions.env`, and installs only when the signature is good and made by that key. The key and fingerprint were checked against AWS's own documentation (key `A6310ACC4672475C`, expires 2027-07-01).
- **Validation evidence:** new test `scripts/install/aws_installer_test.sh` uses throwaway keys and a fake package. It passes for a correctly signed package and refuses a tampered download, a package signed by another key, a missing signature, a key file that does not match the pin, an expired key and a missing key file; no temp folder is left behind. The same test fails against the old installer. The existing installer tests give the same results before and after.
- **Real-package evidence (2026-12-25, Lima VM, Ubuntu 24.04, commit `6f90dce5`):** the AWS CLI x86_64 package (80,830,825 bytes, sha256 `26bcf80dd4a42ea441b4d0e6a993bc517814e4aa2af56d9b943996148cbeae32`) and its signature were downloaded and checked against the pinned key: GOODSIG and VALIDSIG, primary fingerprint `FB5D B77F D5C1 18B8 0511 ADA8 A631 0ACC 4672 475C`, signed by `AWS CLI Team`. `aws_installer_test.sh` passed 10 of 10 on Lima. Report: `logs/validation/lima-aws-signature-20261225T201446Z.txt` on Lima (git-ignored).
- **Not verified:** `i_aws` was not run end to end (no install on a clean host); the check above repeats its signature step outside the installer. The arm64 package was not checked. On the Mac the test is NOT RUN until `gpg` is installed.
- **Residual risk:** this protects against a swapped or corrupted download and a swapped key file. It does not protect against a compromise of AWS's signing key. When AWS rotates the key (the current one expires 2027-07-01), the installer fails closed until the `.asc` file and the pin are updated together.
- **Status:** fix and real-signature check COMPLETE; full install on a clean host NEEDS VERIFICATION.

### SEC-009: Vendor apt repository keys fetched without a fingerprint check
- **Where:** `add_repo` in `install_prereqs_linux.sh` (HashiCorp, Microsoft and similar). Keys are fetched over HTTPS and trusted.
- **Severity:** Low (standard vendor practice, but the fingerprint is not pinned). **Status:** NOT STARTED.

### SEC-010: k3s secrets not encrypted at rest on the Lima VM
- **Source:** recorded in an earlier review in this programme. **Not re-verified in this pass.**
- **Severity:** Medium for a shared or multi-user host; lower for a single-user local lab.
- **Status:** NEEDS VERIFICATION.

### SEC-011: Secret values passed with `--from-literal`
- **Source:** an earlier scan counted 103 uses of `kubectl create secret ... --from-literal`. **Not re-verified in this pass.**
- **Why it matters:** values on a command line can be seen by other users of the machine while the command runs. The README states that secrets never appear on a host command line, so this needs checking against that rule.
- **Severity:** Medium. **Status:** NEEDS VERIFICATION. Proposed: review each use; move values to files or standard input.

### SEC-012: `fetch_kubeconfig.sh` flagged for review
- **Where:** `platform/cloud/kubernetes/bootstrap/fetch_kubeconfig.sh`. Flagged by file name only in an earlier scan; not reviewed.
- **Status:** NOT STARTED.

### SEC-013: Third-party code and binaries kept in the repository
- **What:** `apps/` holds vendored application source (chiefly WordPress, plus IDURAR and Django). The repository also holds a sysbench source archive and the YCSB tool.
- **Not assessed:** versions, known vulnerabilities and provenance. These are demo applications; if one is ever exposed beyond the demo, an out-of-date core is a risk.
- **Status:** NEEDS VERIFICATION.

### SEC-014: Backend security tests are not part of the verification run
- **Evidence:** the verification script runs the Go tests for `ui/backend/ai` only. `ui/backend/server_security_test.go` exists, but the verification does not run it. The README's claims (backend bound to localhost, strict CORS) are therefore not confirmed by that run.
- **Status:** NEEDS VERIFICATION. Proposed: add the rest of the backend tests to the verification.

### SEC-015: TLS per trust boundary
- **Boundaries to assess:** browser to the Node proxy, proxy to the Go backend (localhost), backend to cloud APIs, scripts to the databases, and observability agents to their services.
- **Known evidence:** one example connection string uses `sslmode=require`.
- **Status:** NOT STARTED.

### SEC-016: MongoDB Database Tools package downloaded to a fixed `/tmp` path and installed as root
- **Where:** `i_mongodb_tools` in `install_prereqs_linux.sh`. It fetched the `.deb` with `curl` to `/tmp/<package>` and ran `apt install` on it as root, with no signature or hash check.
- **Severity:** Medium. **Exploitability:** needs a compromise of the download host or network path, or another local user planting a file at the predictable `/tmp` path before the install.
- **Remediation:** the package and its `.sig` are downloaded into a private temp folder; the key in `scripts/install/keys/mongodb-tools-signing-key.asc` must match the pin `RUNSHORE_MONGODB_TOOLS_KEY_FPR` in `versions.env`; `apt` is run only on a package whose signature is good and made by that key.
- **Validation evidence:** a read-only probe on the Lima VM (2026-12-26, version 100.20.1) found a `.deb.sig` next to the `.deb` for all five supported platform and architecture combinations, and the key's fingerprint matched the pin (`D4E4 5C29 2A5C 9496 2F0D 10E1 3132 835C 1D92 5D5B`, created 2020, no expiry). The new test `scripts/install/mongodb_installer_test.sh` (throwaway keys, fake package, fake apt) accepts a correctly signed package and refuses a tampered download, a package signed by another key, a missing signature, a key file that does not match the pin, an expired key, a missing key file and a missing pin; no temp folder is left behind. The same test fails against the old installer.
- **Real-package evidence (2026-12-26, Lima VM, Ubuntu 24.04 x86_64, commit `58985ffc`):** the Database Tools 100.20.1 package for `ubuntu2404-x86_64` (69,147,396 bytes, sha256 `96a9c32b5ea4492a2533151f420e41d5b762559951a1ec916eb3a72886734021`) and its signature were downloaded and checked against the pinned key: GOODSIG and VALIDSIG, primary fingerprint `D4E4 5C29 2A5C 9496 2F0D 10E1 3132 835C 1D92 5D5B`, signed by `MongoDB CLI Tools Release Signing Key`. Both installer tests passed on Lima (`mongodb_installer_test.sh` 13 of 13, `aws_installer_test.sh` 10 of 10). Report: `logs/validation/lima-mongodb-signature-20261226T101439Z.txt` on Lima (git-ignored).
- **Not verified:** `i_mongodb_tools` was not run end to end (no `apt install` on a clean host); the check above repeats its signature step outside the installer. The packages for the other four platform and architecture combinations were not downloaded; the probe showed a `.sig` exists for each.
- **Residual risk:** protects against a swapped or corrupted download and a swapped key file, not against a compromise of MongoDB's signing key. When MongoDB rotates the key, the installer fails closed until the `.asc` file and the pin are updated together. `apt` may print a notice that the download is not sandboxed because the private folder is not readable by the `_apt` user; this is harmless.
- **Status:** fix and real-signature check COMPLETE; full install on a clean host NEEDS VERIFICATION.

### SEC-017: Literal monitoring-user password in the New Relic database configs
- **Where:** `observability/newrelic/image/integrations.d/mysql-config.yml` and `postgresql-config.yml`, line 9 (`PASSWORD:`, user `newrelic`, hosts `mysql-assessment` and `postgres-assessment`). Both files hold the same 15-character value. It is in history since `215d4e92`. A comment in `db-platform/postgres/workload/run_stress2sql.sh` records that this value was an old default with no confirmed relationship to the generated database credentials.
- **Severity:** Low. **Exploitability:** needs network access to the demo databases and the user to exist with that password. The repository owner states the value is not used on any real database (2026-12-26). That statement is not independently verified.
- **Remediation (not done):** read the password from an environment variable or Kubernetes Secret at deploy time, and remove the literal. If the value is ever found in use, rotate it. Removing it from the files does not remove it from history.
- **Status:** NOT STARTED. Needs impact analysis first: the image is built from these files, so the change touches the New Relic deploy path.

## Not assessed

Terraform and Kubernetes manifest misconfiguration, cloud identity and permissions, container image contents, dependency vulnerabilities (npm and Go modules), authentication and authorisation beyond the localhost binding, prompt-injection and data-leak review of Ask AI, and the web-search allow-list. Absence from this register is not evidence of safety.

## Suggested order

1. SEC-017 and SEC-003: remove the literal password from the New Relic configs; rotate anything real. (SEC-004 scan done.)
2. SEC-008 (done), SEC-016, SEC-007: verified downloads for the remaining root-run installers.
3. SEC-011, SEC-010, SEC-012: review how secrets are created, stored and fetched.
4. SEC-014, SEC-015: widen the tests; assess TLS per boundary.
5. SEC-013: record the versions of the vendored applications and tools.
