# ADR-002: Settings Lifecycle

## Status

Accepted

## Decision

Maintain: - `defaults.yml` (generated) - `current.yml` (deployment
settings)

Managed by: - `generate_defaults.sh` - `restore_defaults.sh`

## Rationale

Separates platform-owned defaults from consumer deployment choices.

## Consequences

Restore Defaults is deterministic and repeatable.
