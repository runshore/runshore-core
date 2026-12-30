# Splunk deployment (Kubernetes)

Status: NOT RUN on the clean host.

## What gets deployed

The Splunk Operator (namespace `splunk-operator`, deployment `splunk-operator-controller-manager`) and a Standalone
Splunk in namespace `splunk`. The operator generates the admin secret and its name changes on a real reinstall, so
scripts discover it and never hard-code it. The HEC (event collector) credential is created by
`observability/splunk/lib/ensure_splunk_hec_token.sh`. Settings: `shared/env/splunk.env`.

## Scripts

| Action | Script |
|---|---|
| Deploy | `observability/splunk/deploy/kubernetes/deploy.sh` |
| Validate | `observability/splunk/deploy/kubernetes/validate.sh` |
| Destroy | `observability/splunk/deploy/kubernetes/destroy.sh` |

`validate.sh` waits for DaemonSets and Deployments to be ready, fails if any pod is in image-pull or back-off state,
and sends a real test event to the collector to prove Splunk accepts it.

Splunk collects logs only. PMM and New Relic collect metrics. See `docs/registration/README.md`.
