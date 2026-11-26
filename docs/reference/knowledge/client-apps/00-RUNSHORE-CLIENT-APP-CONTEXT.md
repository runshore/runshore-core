# RunShore Client Applications — Shared Technical Context

**Tags:** `runshore` `client-apps` `macos` `minikube` `kubernetes` `port-forward` `launcher`  
**Last evidence review:** 6 November 2026

## 1. Purpose and boundary

RunShore is a database assessment, observability, learning and decision-support platform. WordPress, IDURAR, Django and the Spring Boot Customer Orders app (SAP ASE, see article 05) are demonstration/client applications connected to databases managed by RunShore. They are not database-platform components and should not be treated as production workloads hosted by RunShore.

The current local demonstration pattern is:

| Client application | Database platform | Local application endpoint | Local database-forward endpoint |
|---|---|---:|---:|
| WordPress | MySQL / Percona XtraDB Cluster (PXC), via HAProxy service | `127.0.0.1:8088` | `127.0.0.1:3307` → service `pxc-db-haproxy:3306` in namespace `mysql` |
| IDURAR | MongoDB / Percona Server for MongoDB (PSMDB), replica set `rs0` | Frontend `127.0.0.1:3000`; backend `127.0.0.1:8888` | `127.0.0.1:27018` → current MongoDB primary, namespace `mongodb` |
| Django | PostgreSQL / CloudNativePG (CNPG), cluster `platform-postgres` | `127.0.0.1:8001` | `127.0.0.1:5433` → `platform-postgres-rw:5432` in namespace `postgres` |

The local ports are deliberate. They avoid using the database engine's default local port where possible and bind application servers to loopback for local demonstrations.

## 2. Central client application launcher

Canonical controller observed during this work:

`tools/client-apps/runshore_apps.sh`

Typical usage:

```bash
bash tools/client-apps/runshore_apps.sh status all
bash tools/client-apps/runshore_apps.sh start wordpress
bash tools/client-apps/runshore_apps.sh stop wordpress
bash tools/client-apps/runshore_apps.sh setup idurar
bash tools/client-apps/runshore_apps.sh start idurar
bash tools/client-apps/runshore_apps.sh start django
```

Use the actual current launcher help/source as authoritative if command syntax or application paths have changed. Earlier notes and refactor staging outputs show that application folders were moved and staged; some historical references therefore show older paths.

## 3. Port-forward keeper behaviour

The shared keeper is:

`platform/lib/keep_forwarding.sh`

The launcher uses it to supervise port-forward processes. This matters because a raw `kubectl port-forward` can stop when a target pod restarts or changes. Do not create a second unmanaged forward on the same local port when the launcher already owns one.

For MongoDB, the forward must follow the current replica-set primary. For PostgreSQL, the `platform-postgres-rw` service provides the write endpoint and the keeper maintains the local connection. WordPress uses the PXC HAProxy service.

Useful local diagnostics:

```bash
lsof -nP -iTCP:3307 -sTCP:LISTEN
lsof -nP -iTCP:27018 -sTCP:LISTEN
lsof -nP -iTCP:5433 -sTCP:LISTEN
lsof -nP -iTCP:8088 -sTCP:LISTEN
lsof -nP -iTCP:8888 -sTCP:LISTEN
lsof -nP -iTCP:3000 -sTCP:LISTEN
lsof -nP -iTCP:8001 -sTCP:LISTEN
```

## 4. Process and log ownership

Client application runtime state and logs are stored outside the repository:

`~/.runshore-apps/`

Examples seen during troubleshooting include:

- `wordpress-setup.log`
- `wordpress-db-forward.log`
- `wordpress-php.log`
- `idurar-mongo-user-setup.log`
- `idurar-npm-backend.log`
- `idurar-npm-frontend.log`
- `idurar-setup.log`
- `django-db-forward.log`
- `django-app.log`

Django setup also writes a timestamped report to `~/Downloads/setup-django-postgres_*.txt`.

Inspect the relevant log rather than repeatedly reinstalling or restarting an application without a diagnosis. Redact credentials before sharing logs.

## 5. General safety and repair rules

1. Check that the expected Kubernetes database service and pods are present and Ready before debugging the client application.
2. Never hard-code transient pod IP addresses. Discover endpoints and replica-set primary identity dynamically.
3. Do not overwrite existing `.env` files, JWT signing keys, database credentials or WordPress salts unnecessarily.
4. Back up configuration before modifying it. Restrict secret-bearing files to owner read/write (`chmod 600`) and containing state directories to owner access (`chmod 700`).
5. Never print passwords, decode Kubernetes Secret values to terminal output, embed secrets into command-line arguments, or store them in Ask AI documents.
6. Make setup operations idempotent: detect existing database, user, app admin and configuration before creating or changing them.
7. Do not drop application tables or delete unrelated application records during routine setup.
8. Distinguish an application process being idle/stopped from the database or observability service being unregistered. They are independent lifecycle states.
9. Validate actual outcomes: database login, application response, a real write/read, and an independent database-side check. Command exit code alone is not sufficient evidence.
10. Preserve unrelated services. The launcher was designed not to stop macOS httpd on ports 80 or 8000.

## 6. Folder-path caution after the client-app refactor

During the week the client-app directory structure was staged/refactored. Older notes reference `~/runshore-demos/...`, while newer notes reference `tools/client-apps/...`. A staging operation also introduced `application/` and `setup/` subfolders for some applications. Do not invent the current canonical application directory from an old path in a support answer. Inspect:

```bash
sed -n '1,80p' tools/client-apps/runshore_apps.sh
find tools/client-apps -maxdepth 4 -name manage.py -o -name wp-load.php -o -name package.json
```

Use the active launcher paths and current file layout, not stale historic paths.
