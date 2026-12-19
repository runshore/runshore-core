# Disk space on the RunShore node

When the Kubernetes node's disk fills, every local database on it can freeze. MySQL and PXC have been seen to stop all writes and then crash. Check free space before restarting a database or recovering a workload.

## Check node disk space (read only)

The DISK SPACE button in the RunShore UI runs this report. You can also run it yourself from the RunShore folder:

```bash
bash scripts/maintenance/free_disk_space.sh --report
```

The report shows free space on the Kubernetes node or nodes of the current context, whether that is the local K3s node or a cloud cluster. When K3s and password-less sudo are available on the host, it also lists the largest container images in K3s containerd. It changes nothing.

## List and remove container images in K3s containerd

Container images for the local cluster live in K3s's own containerd. List them with:

```bash
sudo k3s crictl images
```

Nothing in RunShore removes these images automatically. To remove one image yourself:

```bash
sudo k3s crictl rmi <image>
```

## Free Podman image space on the Linux host

`support/free_docker_space.sh` frees space in the Podman image store on the Linux host. The file name keeps the word "docker" for history; the script works on Podman, not Docker. Run it on the Linux host, in the Lima VM session or the laptop WSL session.

- It removes untagged (dangling) Podman images only.
- It keeps every container, every volume, every tagged image, and everything in K3s containerd.
- It needs Podman and password-less sudo, and it asks for confirmation before it frees anything.

The RunShore customer platform runs its workloads on Kubernetes with K3s and containerd. Do not remove system runtime data as a troubleshooting step.
