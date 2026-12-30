# PMM deployment (Percona Monitoring and Management)

Status: NOT RUN on the clean host.

## What gets deployed

PMM Server in namespace `pmm` (Helm release `pmm`, chart `percona/pmm`, service `monitoring-service` on port 443).
The admin user is `admin`; its credential lives only in the Kubernetes secret `pmm-secret`.

## Scripts

| Action | Script |
|---|---|
| Deploy | `observability/pmm/deploy/kubernetes/deploy_pmm_stack.kubernetes.sh` |
| Validate | `observability/pmm/deploy/kubernetes/validate.sh` |
| Destroy | `observability/pmm/deploy/kubernetes/destroy.sh` |

`deploy_pmm_stack.kubernetes.sh` has eight steps: check the lifecycle scripts exist, deploy PMM Server
(`deploy_pmm.sh`), validate the server, deploy the PMM client
(`observability/pmm/registration/client/kubernetes/deploy.sh`), then register databases only if their resource exists.

`validate.sh` checks prerequisites, namespace, Helm release, StatefulSets, services, storage, pods, and that the API
token held by ADMIN is accepted.

Destroy unregisters the databases from PMM first, then removes the tool.
