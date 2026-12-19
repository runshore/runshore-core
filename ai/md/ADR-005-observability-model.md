# ADR-005: Cloud-native vs Platform-managed Observability

## Status

Accepted

## Decision

Separate cloud-native monitoring from deployable observability products.

### Cloud-native

-   AWS CloudWatch
-   Azure Monitor
-   Google Cloud Monitoring

### Platform-managed

-   PMM
-   New Relic
-   Splunk
-   Datadog

## Rationale

Native services are discovered; platform-managed services are deployed
and lifecycle-managed.

## Consequences

The UI distinguishes native capabilities from deployable integrations.
