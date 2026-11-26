# Splunk Observability Bootstrap

Splunk was introduced as part of the ongoing observability evolution of the platform engineering repository.

Initially observability focused primarily on:
- PMM
- Kubernetes metrics
- New Relic

As the environment matured, it became clear that metrics alone were insufficient during troubleshooting and incident analysis.

This section represents the move toward:
- centralized logging
- event aggregation
- operational correlation
- audit visibility
- platform-wide troubleshooting


# Why Splunk Was Added

As more components were introduced into the platform:
- Kubernetes
- PMM
- MySQL operators
- PITR
- backup orchestration
- Terraform automation
- GitOps tooling

operational troubleshooting became increasingly distributed.

Problems often required correlation between:
- Kubernetes events
- operator logs
- infrastructure behaviour
- workload failures
- reconciliation activity

Splunk was introduced to centralize operational visibility.


# Current Objectives

The current implementation focuses on:
- Kubernetes log collection
- metrics forwarding
- object visibility
- operational telemetry

This deployment is primarily intended for:
- learning observability pipelines
- understanding Kubernetes log aggregation
- building operational troubleshooting workflows


# Operational Lessons

One recurring operational challenge throughout the platform journey was:

metrics explain symptoms
logs explain causes
