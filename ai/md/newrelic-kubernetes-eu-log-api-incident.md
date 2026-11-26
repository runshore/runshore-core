# New Relic Kubernetes Logging --- EU Log API Endpoint Incident

**Date:** 16 August 2026\
**Platform:** Kubernetes / GKE\
**Component:** New Relic Kubernetes logging (`newrelic-logging`)\
**Helm release:** `newrelic-bundle`\
**Chart:** `nri-bundle` 8.0.16

------------------------------------------------------------------------

## 1. Issue

The New Relic Kubernetes logging DaemonSet was repeatedly entering
`CrashLoopBackOff`.

Initial pod state showed all six `newrelic-logging` pods affected:

``` text
newrelic-bundle-newrelic-logging-9r694   0/1   CrashLoopBackOff
newrelic-bundle-newrelic-logging-g7b7j   0/1   CrashLoopBackOff
newrelic-bundle-newrelic-logging-h5pn7   0/1   CrashLoopBackOff
newrelic-bundle-newrelic-logging-jvjjc   0/1   CrashLoopBackOff
newrelic-bundle-newrelic-logging-mt42l   0/1   CrashLoopBackOff
newrelic-bundle-newrelic-logging-xjp49   0/1   CrashLoopBackOff
```

The container was subsequently observed to be restarted by Kubernetes
because its liveness probe failed.

------------------------------------------------------------------------

## 2. Initial Investigation

The New Relic logging DaemonSet was inspected to determine the
configured endpoint and credential source.

The workload used:

``` text
ENDPOINT=https://log-api.newrelic.com/log/v1
LICENSE_KEY -> Secret newrelic-license / key license
```

The Fluent Bit configuration contained:

``` text
[OUTPUT]
    Name           newrelic
    Match          *
    Alias          newrelic-logs-forwarder
    licenseKey     ${LICENSE_KEY}
    endpoint       ${ENDPOINT}
```

The New Relic Secret existed and contained data.

The credential was deliberately not exposed during investigation.

------------------------------------------------------------------------

## 3. Credential Propagation Verification

The repository contained:

``` text
shared/env/newrelic.local.env
```

with the real `NRIA_LICENSE_KEY`.

The deployment path also loaded:

``` text
shared/secrets/runtime/secrets.env
```

where `NEW_RELIC_LICENSE_KEY` was defined.

The Kubernetes deployment script resolves the credential using:

``` bash
LICENSE_KEY="${NEW_RELIC_LICENSE_KEY:-${NRIA_LICENSE_KEY:-}}"
```

Therefore `NEW_RELIC_LICENSE_KEY` takes precedence when present.

A SHA-256 comparison was performed between:

1.  `NEW_RELIC_LICENSE_KEY` selected from
    `shared/secrets/runtime/secrets.env`
2.  `newrelic-license` Kubernetes Secret, `license` key

The result was:

``` text
[MATCH] deploy.sh would select the same credential
```

The Kubernetes Secret therefore was not a stale or different credential
from the repository's active deployment configuration.

------------------------------------------------------------------------

## 4. Fluent Bit Failure Evidence

The logging container image did not provide a `sh` shell, so direct
shell-based inspection using:

``` bash
kubectl exec ... -- sh
```

was not usable.

The pod events provided the important evidence:

``` text
Container newrelic-logging failed liveness probe, will be restarted
Liveness probe failed: HTTP probe failed with statuscode: 500
```

The liveness probe was:

``` yaml
livenessProbe:
  httpGet:
    path: /api/v1/health
    port: 2020
  initialDelaySeconds: 10
  periodSeconds: 30
  timeoutSeconds: 5
```

The underlying Fluent Bit/New Relic output failure was an HTTP `403`
from the New Relic Log API.

This established that the Kubernetes liveness failure was a consequence
of the logging/output failure rather than the original cause.

------------------------------------------------------------------------

## 5. Independent API Test

To distinguish between:

-   Kubernetes Secret wiring,
-   Fluent Bit configuration/runtime, and
-   New Relic API acceptance,

the New Relic Log API was tested independently using a temporary
Kubernetes pod.

The test initially omitted the Secret mount and therefore was
inconclusive.

A second test mounted the existing:

``` text
newrelic-license
```

Secret and used the actual `license` value without exposing it.

The direct request to:

``` text
https://log-api.newrelic.com/log/v1
```

returned:

``` text
HTTP/1.1 403
Content-Length: 2
content-type: application/json; charset=UTF-8

{}
```

This was decisive.

The same Kubernetes credential was rejected when Fluent Bit was removed
from the equation.

Therefore the problem was not caused by:

-   Kubernetes Secret propagation
-   Fluent Bit's credential lookup
-   Fluent Bit's basic HTTP connectivity
-   the Kubernetes liveness probe itself

------------------------------------------------------------------------

## 6. Root Cause

The New Relic credential was an EU-region credential.

The configured endpoint was the US Log API endpoint:

``` text
https://log-api.newrelic.com/log/v1
```

The deployment therefore paired an EU credential with the US New Relic
Log API endpoint.

This resulted in the New Relic API returning:

``` text
HTTP 403
```

The resulting chain was:

``` text
EU New Relic license
        |
        v
newrelic-license Kubernetes Secret
        |
        v
Fluent Bit LICENSE_KEY
        |
        v
US Log API endpoint
https://log-api.newrelic.com/log/v1
        |
        v
HTTP 403
        |
        v
Fluent Bit health = HTTP 500
        |
        v
Kubernetes liveness probe failure
        |
        v
Container restart
        |
        v
CrashLoopBackOff
```

------------------------------------------------------------------------

## 7. Remediation

The repository's New Relic environment configuration was updated to
define the regional Log API endpoint:

``` bash
export NEW_RELIC_LOG_ENDPOINT="${NEW_RELIC_LOG_ENDPOINT:-https://log-api.eu.newrelic.com/log/v1}"
```

The Kubernetes deployment path was then wired to pass this value to the
New Relic Helm chart:

``` bash
--set-string newrelic-logging.endpoint="${NEW_RELIC_LOG_ENDPOINT}" \
```

No credential was replaced.

No Kubernetes Secret was recreated with a different value.

The existing credential was retained.

------------------------------------------------------------------------

## 8. Post-Remediation Verification

The New Relic Kubernetes deployment completed successfully.

Validation reported:

``` text
Kubernetes API       PASS
Namespace             PASS
Helm release          PASS
License secret        PASS
Deployments           3 rolled out   PASS
DaemonSets            3 rolled out   PASS
Pod readiness         15/15 ready    PASS
```

The New Relic logging pods subsequently reported:

``` text
1/1 Running
0 restarts
```

The live DaemonSet configuration was explicitly verified:

``` bash
kubectl get daemonset newrelic-bundle-newrelic-logging \
  -n newrelic \
  -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="ENDPOINT")].value}{"\n"}'
```

Result:

``` text
https://log-api.eu.newrelic.com/log/v1
```

This confirms that the EU endpoint is present in the **running
Kubernetes workload**, not merely in repository configuration.

------------------------------------------------------------------------

## 9. Final State

The final operational state was:

``` text
New Relic Helm release: deployed
New Relic logging pods: 6/6 Running
Logging pod restarts:   0
New Relic pod readiness: 15/15
Validation:             PASS
Log API endpoint:       https://log-api.eu.newrelic.com/log/v1
```

The New Relic Kubernetes logging failure was therefore resolved by
aligning the Log API endpoint with the region of the New Relic
credential.

------------------------------------------------------------------------

## 10. Evidence and Diagnostic Lessons

### Evidence that ruled out credential propagation

-   Kubernetes Secret existed.
-   Secret contained data.
-   Secret matched the repository credential by SHA-256.
-   Active workloads referenced `newrelic-license`.
-   Fluent Bit referenced the Secret through `LICENSE_KEY`.

### Evidence that identified the failure boundary

-   Fluent Bit/New Relic output returned HTTP 403.
-   Fluent Bit health returned HTTP 500.
-   Kubernetes restarted the container because the liveness probe
    failed.
-   An independent API request using the actual Kubernetes Secret also
    returned HTTP 403.

### Evidence that confirmed remediation

-   Helm deployment completed successfully.
-   New Relic validation reported all checks passing.
-   All six logging pods became `Running`.
-   Restart count returned to zero.
-   The live DaemonSet explicitly contained the EU Log API endpoint.

------------------------------------------------------------------------

## 11. Changes Intentionally Not Made

During diagnosis, the following were deliberately left unchanged:

-   New Relic license credential
-   `newrelic-license` Secret value
-   Fluent Bit liveness probe
-   Fluent Bit image
-   Kubernetes logging architecture
-   Helm release structure

The remediation was limited to correcting the regional New Relic Log API
endpoint.

------------------------------------------------------------------------

## 12. Final Configuration Relationship

``` text
shared/env/newrelic.local.env
          |
          | credential
          v
shared/secrets/runtime/secrets.env
          |
          | NEW_RELIC_LICENSE_KEY
          v
observability/newrelic/deploy/kubernetes/deploy.sh
          |
          | newrelic-license Secret
          v
New Relic Helm bundle
          |
          | LICENSE_KEY
          | ENDPOINT
          v
newrelic-logging / Fluent Bit
          |
          v
https://log-api.eu.newrelic.com/log/v1
          |
          v
New Relic Logs
```

**Status: RESOLVED**
