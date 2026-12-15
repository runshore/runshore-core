# RunShore working end to end: containerd edition, customer site, PMM, 7–12 December 2026

What changed this week: RunShore's containerd/K3s edition went from "installs" to **working end to end**.
A separate customer site now runs on the Windows laptop with three databases and three applications.
RunShore connects to it read-only, over TLS, and registers it with PMM. DEMO deploys databases and
registers them alongside it. All four copies of the code (GitHub, Mac, Lima, Windows) end the week on one commit.

For each item: goal or symptom, cause where there was one, what the platform does now, and evidence.
In the order it happened.

Earlier: `docs/history/2026-W48-linux-windows-install-and-v2.6.1.md` (24 Nov: Linux and Windows install, v2.6.1).
Detail:
- Every git command used to sync the copies: `docs/repo-sync/git-sync-walkthrough.md`
- Customer site: repository `runshore/runshore-customer-app` (`README.md`, `scripts/customer_site.sh`)

## At a glance

| Result | Evidence |
|---|---|
| The containerd/K3s edition installs from a checklist and builds Sybase with Podman (no Docker Engine) | `d94fe48`, Wed 9 Dec |
| One rule finds the customer's SAP ASE installer, on macOS, Linux and WSL; RunShore never ships it | `fd2bae3` … `6ae2a88` |
| PMM, Splunk and New Relic each open from the same **Open** button in Connect | `f68552f` |
| Cloud Deploy needs the cloud's name typed (AWS, AZURE, GCP) before anything is created | `345f8cc` |
| PostgreSQL operator pinned (CloudNativePG chart 0.29.2, operator 1.30.2): repeatable deploys | `b2f01cd` |
| New Relic deploys on Kubernetes without Docker | `8451410` |
| A customer site runs in its **own** WSL distro: PostgreSQL 16 + Django, MySQL 8.4 + WordPress, MongoDB 8.0 + IDURAR | customer-app `b09e4d5` … `58b55a9`; all services active, all apps HTTP 200 |
| One launcher on the Mac deploys, checks and verifies the customer site; a VM target is added | `customer_site.sh check / setup / push`, `--target vm` (`cefaad5`) |
| Customer ports are planned per platform, so sites never collide (1xxxx macOS, 2xxxx Windows, 3xxxx VM) | `config/customer-site-ports.conf` (`c0d92ec`) |
| RunShore connects to the customer's MySQL read-only and encrypted | Test: TLS 1.3, `runshore_monitor` cannot change data |
| Observability is optional for customer databases, as in DEMO | `4bc9b2b` |
| A customer database can carry its application's address: an **App** button opens it | `8b7b158` |
| PMM monitors the customer's MySQL and DEMO's databases from one PMM | PMM Inventory: `wordpress-mysql` (customer), `pxc-db`, `platform-postgres` (DEMO), all Up |
| PMM's page stays reachable after a RunShore restart; Open shows an error instead of a dead tab | `5222b0d`; restart proof PASS |
| GitHub, Mac, Lima and Windows on one commit; Windows' backend rebuilt | all at `c54c857` |

## 1. Containerd edition: installs cleanly (Wed 9 Dec)

**Goal:** RunShore on K3s with containerd only, so no Docker Engine is needed on the client machine.

**What it does now:**
- A database relay with `socat`, a Java 25 gate and a recorded deploy state.
- A setup checklist; the Sybase image is built with Podman.
- The installer checks each tool it needs separately (venv, pip, Java 25, maven, php, socat).
- `sqsh` is built against FreeTDS from Ubuntu's multiarch folder, and its clean-up no longer fails after a good build.

**SAP ASE media:** one shared helper, `sap_media.sh`, resolves, validates and stages the installer. The image build,
setup status and ADMIN all find the installer by that same rule. macOS, Linux and WSL setup offer to stage it,
and Podman is only needed when Sybase is actually built. The customer downloads the installer from SAP themselves;
RunShore never bundles or downloads it.

Commits: `d94fe48`, `2957340`, `294f772`, `dced790`, `274a51f`, `fd2bae3`, `13faf0f`, `362e172`, `35308a7`, `6ae2a88`.

## 2. Consistency and safety in the UI (Thu 10 Dec)

| Commit | Change |
|---|---|
| `f68552f` | Connect: one **Open** button for PMM, Splunk and New Relic; Lima forwards the tool and app ports |
| `c0f38af` | Capacity warning uses neutral cluster wording (no Minikube) |
| `81fa30f` | DEMO Monitor works for demo databases; the Activity feed is readable |
| `260087f` | Ask AI fits its panel: the conversation scrolls and the text box stays visible |
| `345f8cc` | Cloud Deploy asks for the cloud's name before anything is created (destroy: yes/no) |
| `b2f01cd` | CloudNativePG pinned to chart 0.29.2 (operator 1.30.2) |
| `8451410` | New Relic's Kubernetes deploy no longer depends on Docker |
| `7cef0e3` | Customer installation prerequisites documented |

**Policy decisions recorded this week:**
- CloudWatch is left out of the app for now; it comes back with MariaDB on RDS.
- SAP ASE runs only in DEMO, on local Kubernetes, for reference. It is removed from Customer and switched off in INHOUSE, with the code kept in git.

## 3. The customer site (Thu 10 – Sat 12 Dec)

**Goal:** a realistic customer to test against, which RunShore does not own. It lives in its own repository,
`runshore/runshore-customer-app`, and its own WSL distro, `RunShore-Customer-Ubuntu-24.04`. RunShore's
distro on the laptop is never touched.

| Database | Application | Notes |
|---|---|---|
| PostgreSQL 16, from **PGDG** (apt.postgresql.org), signing key checked by fingerprint | Django, port 8101 | the duplicate hard-coded database settings were removed |
| MySQL 8.4 LTS, port 3307 | WordPress via Apache, port 8188 | |
| MongoDB 8.0, TLS and authentication | IDURAR (Node 24), port 8988 | |

Each database has a read-only `runshore_monitor` account, and its password never appears in logs.

**One launcher, run from the Mac:** `scripts/customer_site.sh`.
- `check`: read-only; every command is printed with its reason.
- `setup`: all stages, each verified.
- `push <file>`: backs up first and refuses secrets.
- `--no-sync`.
- Since `c0d92ec`, the platform is named in the command (`windows`, `vm`; `macos` is reserved), and the published ports come from `config/customer-site-ports.conf`.

**VM target** (`cefaad5`): the same site in an Ubuntu VM in Lima on the Mac, for customers who host on VMware or similar.
Sized 4 CPUs, 6 GiB and 40 GiB, reached through the Mac. Planned ports are 35432, 33307, 37017, 38101, 38188 and 38988.

Commits: `b09e4d5`, `afdb718`, `fe9cfbd`, `5741039`, `1b834ea`, `58b55a9`, `cefaad5`, `c0d92ec`.

## 4. RunShore meets the customer (Fri 11 – Sat 12 Dec)

**Test on the customer's MySQL** (`wordpress-mysql`, `192.168.0.120:3307`) passed:
- RunShore's host reaches it over the network;
- `runshore_monitor` is accepted on MySQL 8.4.13;
- the connection is encrypted with TLS 1.3;
- the account has no right to change data;
- `performance_schema` is on.

**Observability optional** (`4bc9b2b`): Test, Discover and Activity use no observability tool, so PMM, New Relic
and Splunk are each chosen per database, as in DEMO.

**Application URL** (`8b7b158`): an optional address on each database record, which RunShore checks
(http or https, a host, no user name or password in it). An **App** button next to Info opens it.

**Register with PMM:**
- **Symptom:** the first attempt failed with *"failed to get connection service info: timeout"*.
- **Cause:** PMM's own log showed its connection check passed in 0.26 s. Its second step allows a fixed 3 seconds, and each new connection through Windows' port forwarding takes 0.3–0.6 s. It was not DNS and not a conflict with DEMO.
- **Outcome:** a retry succeeded. PMM now lists `wordpress-mysql` (environment `customer`) next to DEMO's `pxc-db` and `platform-postgres`. One PMM, `pmm-0`, collects all three; the address and the Environment label tell them apart.

**PMM's page after a restart** (`5222b0d`):
- **Symptom:** PMM's page "refused to connect" after RunShore restarted.
- **Cause:** systemd stops every process a service started, including the port forward to PMM. The Open button opened the tab even when restarting the forward failed.
- **What it does now:**
  - Started by RunShore, the forward runs as its own unit (`runshore-pmm-web-access`, `runshore-splunk-web-access`).
  - Open shows the error instead of a dead tab.
  - Links use the host RunShore was opened on, ready for RunShore on its own server.
- **Proof:** the forward was started by the backend, `runshore-stack` was restarted, and the forward was still active; PMM answered HTTP 200 from the Mac.

## 5. Four copies, one commit (Thu 10 – Sat 12 Dec)

**How the code moves now:**
- **RunShore:** commits are made in Lima, where the code is built and tested. The Mac pushes to GitHub.
- **Moving commits:** Lima and Windows receive them as **git bundles**, checked by SHA-256, because only the Mac can sign in to GitHub.
- **Safety:** every copy only fast-forwards. Nothing is reset, stashed or force-pushed.

**Fixes along the way:**
- The Windows sync hung waiting on GitHub. It now uses `scp` into the Windows profile and `wslpath`.
- Fast-forwards are no longer blocked by local copies that already match the commit: they are compared, then moved aside.

**End of week:**

| Repository | GitHub | Mac | Lima | Windows |
|---|---|---|---|---|
| `runshore-v2-containerd` | `c54c857` | `c54c857` | `c54c857` | `c54c857` (backend rebuilt) |
| `runshore-customer-app` | `c0d92ec` | `c0d92ec` | n/a | laptop catch-up next |

The full command-by-command account is in `docs/repo-sync/git-sync-walkthrough.md`.

## Open at the end of the week

1. The laptop's customer copy catches up to `c0d92ec`; then `customer_site.sh vm setup` builds the VM site.
2. MongoDB listens only on `127.0.0.1`, so RunShore cannot reach it yet. Opening it to the network, with TLS and authentication kept, needs approval.
3. Windows' port forwarding is refreshed at boot (the WSL address changes). The stale port 5000 entry goes, and the 2xxxx ports are applied. Needs approval.
4. MySQL installer hardening: `skip_name_resolve` and a higher `max_connect_errors`. The connection-error count from Windows' NAT address was 8 of 100.
5. Test New Relic's network check reports "cannot reach" even though other pods reach the database. A read-only diagnostic is ready (`tools/ui/runshore-v2-newrelic-net-diagnose-20261212.sh`).
6. Commit the removal of the stray empty file `27017`, this page and the git walkthrough, and add both pages to Ask AI's `knowledge/manifest.txt`.
7. Hide the Customer and INHOUSE workspaces (DEMO only for now), add the SAP ASE "reference only" notice in DEMO, and switch the UI font to Helvetica Neue.
