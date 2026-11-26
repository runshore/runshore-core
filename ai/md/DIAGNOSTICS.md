# Resource Diagnostics

Each deployed database or observability resource has its own read-only diagnostic
entry point using the same orchestration-style dispatcher pattern.

## Resource scripts

- `observability/postgres/validation/diagnose.sh`
- `observability/mysql/validation/diagnose.sh`
- `observability/mongodb/validation/diagnose.sh`
- `observability/sybase/validation/diagnose.sh`
- `observability/pmm/validation/diagnose.sh`
- `observability/newrelic/validation/diagnose.sh`
- `observability/splunk/validation/diagnose.sh`

## Top-level dispatcher

```bash
bash observability/diagnose
```

With no arguments it lists the resources.

A resource with no function lists that resource's diagnostic functions:

```bash
bash observability/diagnose splunk
```

A specific function:

```bash
bash observability/diagnose splunk storage
bash observability/diagnose mysql workloads
bash observability/diagnose postgres events
```

A complete resource diagnostic:

```bash
bash observability/diagnose splunk all
bash observability/diagnose mysql all
```

## Standard function contract

Every resource exposes:

- `prerequisites`
- `namespace`
- `workloads`
- `storage`
- `services`
- `secrets`
- `events`
- `config`
- `connectivity`
- `summary`
- `all`

The resource-specific scripts should then be extended with platform-specific
diagnostics only where the repository has confirmed commands and configuration.
The generic checks must not be presented as proof of database-specific health.

All scripts are intended to be read-only. Secret values are never printed.
