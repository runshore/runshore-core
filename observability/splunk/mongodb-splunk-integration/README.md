# MongoDB → Splunk HEC Integration

This integration connects the existing Percona Operator for MongoDB Fluent Bit
`logs` sidecar to the existing Splunk Enterprise HEC endpoint.

## Architecture

```text
MongoDB mongod
    |
    v
Percona Fluent Bit logs sidecar
    |
    | native Splunk output / HTTPS
    v
Splunk Enterprise HEC :8088
    |
    v
main / mongodb:mongod
```

MinIO remains the MongoDB PBM/S3-compatible backup target and is not modified by
this integration.

## Scripts

```text
deploy/discover.sh
deploy/configure.sh
validation/validate.sh
destroy/remove.sh
```

Every script exposes named functions. With no argument it displays the available
functions.

## Deployment

First perform read-only discovery:

```bash
bash observability/splunk/mongodb-splunk-integration/deploy/discover.sh all
```

Then configure:

```bash
bash observability/splunk/mongodb-splunk-integration/deploy/configure.sh all
```

Validate:

```bash
bash observability/splunk/mongodb-splunk-integration/validation/validate.sh all
```

The deployment creates a MongoDB-namespace Secret containing the Splunk HEC
token, sourced from the existing Splunk runtime Secret. The token is never
printed.

A pre-change PSMDB manifest is written to:

```text
shared/state/mongodb-splunk/
```

The configuration script refuses to overwrite an existing custom
`spec.logcollector.configuration`.

## Removal

Restore the pre-integration PSMDB configuration and remove the integration
Secret:

```bash
bash observability/splunk/mongodb-splunk-integration/destroy/remove.sh all
```

This does not destroy MongoDB, MinIO, Splunk Enterprise, or the Splunk Operator.
