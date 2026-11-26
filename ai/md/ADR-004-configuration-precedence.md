# ADR-004: Configuration Precedence

## Status

Accepted

## Decision

Configuration precedence is:

1.  Common defaults
2.  Provider defaults
3.  Deployment settings (`current.yml`)
4.  Effective configuration

## Rationale

Ensures deterministic configuration resolution.

## Consequences

`load.sh` is the configuration resolver.
