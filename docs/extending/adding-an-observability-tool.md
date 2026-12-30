# How to add an observability tool

Current tools: PMM, New Relic, Splunk. This describes what a fourth tool would need. Status: a map from reading the
code, not a tested procedure.

## 1. Deploy contract

Create `observability/<tool>/deploy/kubernetes/` with `deploy.sh`, `validate.sh`, `destroy.sh`. Unlike databases, the
tool scripts are mapped by name, not discovered: add them to `supportedKubernetesObservabilityScripts` in
`ui/backend/routes/platform_kubernetes.go`. Add the tool to `ValidObservabilityTools` in
`ui/backend/catalog/validation.go`. Keep any licence key or credential in a Kubernetes secret, resolved from the ADMIN
screen first, never printed. Discover generated secret names; do not hard-code them.

## 2. Registration per database

For each of PostgreSQL, MySQL and MongoDB add `register.sh`, `unregister.sh`, `validate.sh` under
`observability/<tool>/registration/kubernetes/<database>/` and add all nine table entries for the actions in
`ui/backend/routes/registration.go`. Decide per database what the tool collects (metrics, logs or both) and say so in
the registration document.

The scripts must:

- converge (remove old registration, then register);
- create a read-only monitoring account;
- end with a check that data really reaches the tool, not only that configuration was written;
- write any success marker only after the whole workflow passes.

## 3. Destroy guard and status

`ui/backend/routes/observability_destroy_guard.go` and `registration_status.go` decide whether a database is registered.
The tool must be recognised by both so the screen and the guard agree. Destroy must unregister databases first
(`observabilityDestroyCommand`).

## 4. Customer databases

Add `observability/<tool>/registration/remote/<engine>/customer_db.sh` for each engine and add the tool to
`customerDBTools` in `ui/backend/routes/observe_customer_databases_store.go` and to the tool list in
`ui/backend/routes/observe_customer_collectors.go`. Follow the output protocol in `docs/registration/README.md`.

## 5. Frontend and corpus

Add the tool to `ui/frontend/src/components/shared/obsTools.js`. Write `docs/deployment-guides/<tool>-deployment.md`
and add it to `knowledge/manifest.txt`.

## 6. Cloud scopes

The scripts are the same for all scopes. Check each one that touches a cluster against `kubernetes`, `aws`, `azure`
and `gcp`, and record anything not tested as NOT RUN.
