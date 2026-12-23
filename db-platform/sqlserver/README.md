# Microsoft SQL Server

Microsoft SQL Server (Linux container) as a RunShore database platform on Kubernetes.
Single instance, PVC-backed, deployed into the namespace `sqlserver`.

## Scripts (`deploy/kubernetes/`)

| Script | What it does |
|---|---|
| `deploy.sh` | Idempotent. Creates the namespace, records the licence acceptance, creates the credentials Secret once, applies the manifest, waits for SQL readiness. A second run changes nothing. |
| `validate.sh` | Read-only checks: namespace, licence record, Secret keys, Deployment, Pod, Service, storage, SQL login, system databases. |
| `destroy.sh` | Removes the namespace, the Secret, the licence record and the storage, including the data. Safe to run when nothing is deployed. |

## Edition and licence

- Default image: `mcr.microsoft.com/mssql/server:2022-latest` (override with `SQLSERVER_IMAGE`).
- Edition: **Developer** (`SQLSERVER_PID`). Developer edition is licensed for development and test only, not for production.
- The Microsoft licence terms must be accepted explicitly: `deploy.sh` asks at a terminal, or accepts
  `SQLSERVER_ACCEPT_EULA=Y` set by the person running it. Acceptance is recorded in the ConfigMap `sqlserver-eula`;
  the container cannot start without it.

## Settings (environment variables)

| Variable | Default | Meaning |
|---|---|---|
| `SQLSERVER_NAMESPACE` | `sqlserver` | Namespace |
| `SQLSERVER_IMAGE` | `mcr.microsoft.com/mssql/server:2022-latest` | Container image |
| `SQLSERVER_PID` | `Developer` | `Developer` or `Express` |
| `SQLSERVER_MEMORY_LIMIT_MB` | `2048` | SQL Server memory cap (minimum 2048) |
| `SQLSERVER_SA_PASSWORD` | generated | sa password used only when the Secret does not exist yet; never printed |
| `SQLSERVER_ACCEPT_EULA` | unset | Set to `Y` to accept the licence without a prompt |

## Runtime output

`runtime/` (git-ignored) holds `deployment.json` and the logs.
