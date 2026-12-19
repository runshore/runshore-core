# Building and restarting after a change (2 Nov 2026)

## What needs what
| Changed | Do | Then |
|---|---|---|
| Go backend (ui/backend) | scripts/dev/rebuild.sh backend | restart the backend (port 8080) |
| React UI source (ui/frontend/src) | nothing for the dev server (5173 reloads itself) | - |
| Built UI served from ui/frontend/dist | scripts/dev/rebuild.sh frontend | restart the gateway if it serves dist |
| Gateway (ui/frontend/src/server/proxy.js) | - | restart the gateway (port 9999) |
| Registry JSON or files in docs/reference | nothing | - (read on every question) |
| Shell scripts | nothing | - (read each time they run) |

The backend runs a PREBUILT binary (ui/backend/database-assessment-platform). A Go source
change does nothing until the binary is rebuilt and the backend restarted.

## scripts/dev/rebuild.sh (design, verified 2 Nov)
backend: gofmt check, go vet and go test on all packages once, go build, then - after you
confirm - backs up the old binary and replaces it. Stops before changing anything if a check fails.
frontend: npm run build into ui/frontend/dist, backing up the old dist and restoring it on failure.
all: both. It never stops or starts services.
scripts/dev holds developer tools (not shipped to clients); scripts/runtime holds what the
platform itself runs (manage-stack.sh, stop_inflight.sh).

## Backups
Change scripts back up every file they change under ~/Downloads/runshore_backups/<name>_<time>
on the Mac, and restore it if tests fail.

## Scopes
Kubernetes (local Minikube), AWS EKS, Azure AKS, GCP GKE. Docker is hidden everywhere;
its code and old evidence are kept. Local material and cloud material are kept separate.
