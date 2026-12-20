---
title: Kubernetes VALIDATE ends with silent "exit status 85"
date: 2026-10-09
area: VALIDATE, bash strict mode
commit: e1b184e
script: fix_validate_guard_strict.sh
---

# Kubernetes VALIDATE silent "exit status 85"

## Symptom
After fix 05, Kubernetes VALIDATE printed **nothing** between the header and footer:
```
Command:  platform/local/minikube/validate.sh
==================================================
 EXECUTION COMPLETE
Status:   error
Error:    exit status 85
```

## Root cause
`platform/local/minikube/validate.sh` runs with `set -Eeuo pipefail` (strict mode: stop at the first failing command).
The guard did:
```bash
out="$(minikube status -p "${p}" 2>&1)"     # minikube exits 85 = profile not found
if [[ $? -eq 0 ]]; then ...
```
Under `set -e`, a failing command substitution in an assignment **ends the script immediately** with that exit code (85),
before the "not deployed" message. The tests for fix 05 ran the guard without `set -e`, so they missed it.
Two similar latent spots: `where="subscription $(az account show ...)"` (Azure) and `$(aws configure get region)` inside a default (AWS).

## Fix
```bash
local mrc=0; out="$(minikube status -p "${p}" 2>&1)" || mrc=$?
if [[ ${mrc} -eq 0 ]]; then ...
```
plus `|| true` on the Azure and AWS lookups. Tests now run inside `bash -c "set -Eeuo pipefail; ..."` for all five scopes (17 cases),
then the real validate scripts are run live and must each print a message.

## Live result 2026-10-09
```
platform/local/minikube/validate.sh            not deployed -> OK (exit 0)
platform/local/docker/validate.sh              something is running -> full check ran (exit 0)
platform/cloud/aws/orchestrator/validate.sh    not deployed -> OK (exit 0)
platform/cloud/azure/orchestrator/validate.sh  not deployed -> OK (exit 0)
platform/cloud/gcp/orchestrator/validate.sh    not deployed -> OK (exit 0)
```

## Rules learned
- An exit code with **no output** in a strict-mode script usually means a command substitution or command failed under `set -e`. The exit code is the failing command's code (minikube 85 = profile not found, 7 = stopped).
- In code that may be sourced into strict-mode scripts: capture status with `x="$(cmd)" || rc=$?`, add `|| true` to lookups that may fail, initialise all `local` variables (for `set -u`).
- **Test in the same mode the code runs in.** Test harness must use `set -Eeuo pipefail` when the real callers do.
