# Runtime State Policy

## Purpose

Separate source-controlled assets from generated platform state.

## Source Controlled

These directories contain platform definitions and must be committed.

- database-platforms/
- observability/
- cloud/
- infrastructure/
- shared/
- tools/
- docs/

## Generated Runtime State

These directories are created by platform execution and should not be committed.

Examples:

- runtime/logs
- runtime/assessments
- runtime/backups
- runtime/evidence
- runtime/state

## Design Principle

The platform must be capable of rebuilding generated runtime state from source-controlled definitions.

Runtime state is disposable.

Platform definitions are authoritative.

## Future Direction

The runtime directory will become the platform state location.

Examples:

runtime/
├── assessments
├── backups
├── evidence
├── logs
└── state

These artifacts are outputs of platform execution and are not considered source code.
