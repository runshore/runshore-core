# ADR-001: Configuration Framework

## Status

Accepted

## Decision

Adopt a layered configuration framework separating: - Common defaults -
Provider defaults - Deployment settings - Runtime exports

## Rationale

Provides deterministic configuration resolution and removes hardcoded
values from deployment scripts.

## Consequences

All deployment tooling consumes `load.sh` and `export.sh`.
