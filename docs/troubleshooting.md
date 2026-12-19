# RunShore troubleshooting

Use the platform's read-only validation before changing services or database state:

```bash
bash scripts/install/linux_host.sh validate
```

For common installation and operational issues, see:

- [Common failures](troubleshooting/common-failures.md)
- [Runbooks](runbooks/)
- [Client setup and configuration](CLIENT_SETUP.md)

RunShore's customer platform uses Kubernetes with K3s/containerd for local
workloads. The customer installation does not install or manage alternative
container runtimes. Do not remove system runtime data as a troubleshooting step.

When reporting an issue, include the exact command, its complete output, the
RunShore version from `VERSION`, and the platform path (macOS/Lima, Linux, or
Windows/WSL2). Remove credentials and tokens from logs before sharing them.
