# Customer site runbook (the Windows laptop)

How to deploy, check and rebuild the **customer site**: the stand-in for a customer's own machines.
The customer's applications and databases run on the Windows laptop in WSL. RunShore (on the Mac)
only connects to them, read-only. Only DEMO hosts databases inside RunShore.

Every script below:

- runs **on the Mac** (any Terminal) and reaches the laptop itself over `ssh runshore-laptop`,
  then `wsl.exe -d RunShore-Ubuntu-24.04`;
- asks before it changes anything ("Type y and Enter …") and asks for the WSL sudo password once;
- is **idempotent**: running it again changes nothing that is already right;
- logs to `logs/environments/<name>-<time>.log` on the Mac and copies the output to the clipboard;
- never prints a password. Passwords made on the laptop live only in `~/.runshore-customer/*.env`
  (mode 0600) there.

## What runs where

| Customer app | Database | Port (laptop) | RunShore name | Observability |
|---|---|---|---|---|
| WordPress | MySQL 8.0 | 3307 | wordpress-mysql | PMM |
| Django | PostgreSQL 16 (database `django`) | 5432 | django-pg | PMM |
| IDURAR (web :3000, api :8888) | MongoDB 8.0 (database `idurar`, TLS) | 27017 | idurar-mongodb | PMM |
| Customer Orders, Spring Boot (:8082) | SAP ASE 16.1 (database `runshore_app`) | 5000 | (adapter to build) | New Relic + Splunk only (PMM does not support ASE) |

The laptop's address on the LAN is `192.168.0.120`. Windows forwards each database port to WSL
(`netsh portproxy`) with a firewall rule for the local subnet.

## Before you start (once per Mac)

- `local/machines.env` sets `RS_WIN_USER` (the WSL user, `baptilin`) and `RS_LAN_IP` (`192.168.0.120`).
- `ssh runshore-laptop` works without a password (Windows OpenSSH, key in `~/.ssh`).
- The laptop is awake and on the network. Every script stops with "The laptop is not reachable" otherwise.
- RunShore runs on the Mac (`bash scripts/runtime/manage-stack.sh`), with the Kubernetes platform deployed.
- For SAP ASE: version 1's saved image `software/sybase/images/sybase-ase-installed.tar` (3 GB,
  git-ignored, copied by hand; also on the Linux VM) and `db-platform/sybase/image/response-file.txt`
  (holds the ASE `sa` password).

## Deploy, in this order

### 0. Look before changing anything (read-only)

```
bash "$(ls -t ~/runshore-v2/tools/environments/runshore-customer-site-check*.sh | head -1)"
```

Shows the laptop's ports and which program holds each, tools (node, java, mvn, kubectl …),
memory, disk, the repo commit, and the Windows port forwards. Changes nothing.

### 1. MySQL + WordPress, PostgreSQL + Django

These were set up on the laptop by hand, before the scripts below existed. **No single script
recreates them yet**: that is a gap to close (a `runshore-customer-mysql-wsl.sh` and
`runshore-customer-postgresql-wsl.sh` in the same style). Today they run as the system services
`mysql` and `postgresql` in WSL.

### 2. MongoDB (customer site database for IDURAR)

```
bash "$(ls -t ~/runshore-v2/tools/environments/runshore-customer-mongodb-wsl*.sh | head -1)"
```

Installs MongoDB 8.0 from MongoDB's repository; TLS required (self-signed certificate in
`/etc/mongod-runshore`), login required, profiler `slowOp`; administrator `runshore_admin`; the
read-only monitoring account `runshore_monitor` (role `pmmMonitor`); Windows port forward 27017.

### 3. IDURAR on that MongoDB

```
bash "$(ls -t ~/runshore-v2/tools/environments/runshore-customer-idurar-wsl*.sh | head -1)"
```

Database `idurar` with user `idurar` (`readWrite` on `idurar` only), IDURAR's `backend/.env`,
`npm install` if needed, IDURAR's own setup (demo admin), starts the backend (:8888) and the
frontend (:3000). Then adds `idurar-mongodb` to RunShore, tests it, and offers to register it with PMM.
IDURAR: `http://localhost:3000/` on the laptop (demo login from its setup: admin@demo.com / admin123).

### 4. SAP ASE (customer site database for Customer Orders)

```
bash "$(ls -t ~/runshore-v2/tools/environments/runshore-customer-sybase-wsl*.sh | head -1)"
```

No Docker and no SAP installer: it takes ASE from version 1's saved image.

1. Copies the image's ASE layer (2.1 GB) to the laptop: `scp` to Windows, then into WSL. A few
   minutes over a cable. Skipped when `~/.runshore-customer/ase-layer.tar` is already there and its
   SHA-256 matches.
2. Unpacks `/opt/sap`, user `sybase`, the `libaio.so.1` link (Ubuntu 24.04 names it `libaio.so.1t64`).
3. Service `runshore-ase` (systemd): `/opt/sap/runshore-ase-start.sh` rewrites ASE's interfaces file
   at every start with 127.0.0.1 and WSL's current address (it can change after a restart), port 5000.
4. As `sa`: monitoring switched on (the settings version 1's New Relic registration uses); database
   `runshore_app` on its own devices (500 MB data, 200 MB log); logins `runshore_app` (SELECT only),
   `runshore_workload` (writes to orders only), `runshore_monitor` (`mon_role` only, no `sa_role` or
   `sso_role`); version 1's schema and seed data from `apps/sybase-java/sql`, with their checks.
5. Windows port forward 5000.

Licence: the image runs ASE in SAP's **grace period** (no licence key), counted from the image build
(27 Nov 2026). Fine for testing; after it ends ASE needs a licence or Developer Edition key.

Its expose step reports `[FAIL] port 5000 listens only locally` — a **false alarm**: ASE listens on
WSL's own address, which is what the port forward uses, and the same step then reaches the port from
the Mac, the Linux VM and the PMM pod. (To fix in `runshore-customer-site-expose.sh`.)

### 5. Customer Orders (Spring Boot) on that ASE

```
bash "$(ls -t ~/runshore-v2/tools/environments/runshore-customer-sybasejava-wsl*.sh | head -1)"
```

Java 25 and Maven from Ubuntu (if missing); jConnect 16.1 (`/opt/sap/jConnect-16_1/classes/jconn42.jar`,
shipped with ASE) into the Maven repository; builds version 1's `apps/sybase-java` (only when the code
changed); starts Customer Orders on :8082 as `runshore_app`; checks `/api/health` and
`/api/summary`; runs version 1's bounded smoke workload as `runshore_workload` (+4 orders, then stops).
Customer Orders: `http://localhost:8082/` on the laptop.

First run (29 Nov 2026): Java 25.0.5 and Maven 3.8.7 installed, app built (23 MB), `/api/health`
`"database":"connected", "status":"UP"`, smoke workload 6 cycles / 4 commits / 2 rollbacks verified
absent / 0 failed, orders 3 → 7.

### 6. Register in RunShore

In RunShore: **Customer → Databases → Manage ›** on the row → tick the tool → **Apply**.
A database must pass **Test connection** first. MySQL, PostgreSQL and MongoDB register with PMM.
New Relic and Splunk registration for customer databases, and the RunShore Sybase adapter, are
**not built yet** (see below).

## Where things are on the laptop (WSL)

| What | Where |
|---|---|
| Passwords made on the laptop | `~/.runshore-customer/*.env` (0600): `mongodb-admin.env`, `sybase-app.env`, `sybase-workload.env`, `sybase-monitor.env` |
| Logs of the laptop steps | `~/.runshore-customer/logs/` (IDURAR, Spring build/app/workload) |
| ASE | `/opt/sap`, errorlog `/opt/sap/ASE-16_1/install/SYBASE.log`, service `runshore-ase` |
| MongoDB TLS certificate | `/etc/mongod-runshore/` |

## Day to day

- Start / stop ASE (in WSL): `sudo systemctl start runshore-ase` / `sudo systemctl stop runshore-ase`.
- After the laptop restarts: run the scripts again in the order above; each one only starts what is
  stopped and repairs what is missing.
- The Windows port forwards and firewall rules:
  `bash tools/environments/runshore-customer-site-expose.sh status --engine none --port <port>`.

## Troubleshooting

- **"The laptop is not reachable"**: wake it, check it is on the network, then run again.
- **A large copy is slow**: watch it from a second Mac Terminal (the scripts print how); WSL can be
  slow reading from `C:`. A cable helps.
- **"Wsl/Service/WSAETIMEDOUT"** in a watcher: WSL was busy; harmless, the next check answers.
- **RunShore backend changes need a rebuild**: `bash scripts/runtime/manage-stack.sh full`; stop the
  Linux VM first (`limactl stop runshore-linux`), as it forwards RunShore's ports.

## Not built yet

1. TLS for ASE (certificate + `enable ssl` + restart), so every customer database uses TLS.
2. RunShore's Sybase adapter (Test from the Mac with `tsql`) and `ordersdb` in RunShore.
3. New Relic and Splunk registration for customer databases (all four engines), reusing version 1's
   registration settings.
4. Scripts for the laptop's MySQL + WordPress and PostgreSQL + Django (step 1).
5. The expose script's false alarm for a listener on WSL's own address.
