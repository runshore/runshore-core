# AI Agent — Read-Only Context Suite

This is the first, read-only AI Agent layer for the Database Assessment Platform.

It does not execute deployment, database, Kubernetes, Docker, or observability operations.
It gathers bounded platform context for a future AI chat interface.

## Install

Extract this archive at the repository root:

```bash
tar -xzf ai-agent-readonly-suite.tar.gz
```

## Validate

```bash
bash ai/agent/validate/validate_context.sh
```

## Build context

```bash
bash ai/agent/context/build_context.sh
```

## Design boundary

- Capability definitions come from `ai/md/capability-catalogue.md`.
- Deployment configuration is read from existing runtime state files where present.
- Assessment information is evidence availability, not an invented assessment status.
- Observability discovery is repository presence only; it does not claim live telemetry health.
- Secrets are intentionally excluded.
- No arbitrary shell execution is exposed to the AI.
