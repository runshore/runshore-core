# SAP ASE image (customer-supplied media)

RunShore can assess SAP ASE (Sybase) as a migration source. SAP ASE is licensed
SAP software and is **not** included in this distribution. You must obtain the
installer using your organisation's SAP account and entitlement.

The RunShore customer platform runs database workloads on Kubernetes with
K3s/containerd. For the optional SAP ASE image-build step, RunShore uses
**Podman as a build tool**. Podman creates an OCI-compatible image archive;
the deploy workflow imports that archive into K3s/containerd. Podman is not the
Kubernetes runtime. Docker Engine and Docker Desktop are not required.

## 1. Obtain the SAP installer

Obtain `ASE_Suite.linuxamd64.tgz` directly from SAP using your organisation's
SAP account and licence (SAP for Me / SAP Software Download Center). RunShore
does not download, mirror, bundle, or redistribute the installer.

## 2. Supply the media to RunShore

In Setup or ADMIN, set **SAP ASE Installer Folder** to the directory containing
`ASE_Suite.linuxamd64.tgz`. Alternatively, place the archive in
`software/sybase/media/`, or set `SYBASE_ASE_MEDIA` to the directory or file.

RunShore validates the supplied archive before unpacking it. The archive is
unpacked into RunShore's own `software/sybase/media/unpacked/` directory; it is
not unpacked beside or modified in the customer-supplied location. Never commit
the SAP installer or a completed ASE image to source control or a public release.

## 3. Install the optional image-build prerequisite

Podman is required only when building the SAP ASE image. It is not required for
MySQL, PostgreSQL, MongoDB, or the K3s/containerd runtime itself. Install the
Sybase-specific prerequisite profile from the Linux RunShore directory:

```bash
bash scripts/install/install_prereqs_linux.sh --only sybase
```

The installer records Podman if it installs it. Pre-existing tools are not
recorded as RunShore-installed prerequisites.

## 4. Build the SAP ASE image

The normal Sybase DEPLOY workflow checks whether the image is already present
in K3s. If it is missing and the supplied media and Podman are available, the
workflow invokes the image builder automatically. To run the build explicitly:

```bash
bash db-platform/sybase/image/build.sh
```

The builder validates the SAP archive, builds a Rocky Linux base image with
Podman, installs ASE using the supplied response-file configuration, validates
the resulting ASE runtime, and saves the image as:

- `software/sybase/images/sybase-ase-installed.tar`
- `software/sybase/images/sybase-ase-installed.tar.sha256`

The build log is written under `db-platform/sybase/runtime/logs/`. A failed
build preserves its builder container for diagnosis. Inspect it with:

```bash
sudo podman exec -it sybase-ase-image-builder bash
```

## 5. Import into K3s/containerd

When the current Kubernetes context is `k3s`, the Sybase deploy workflow checks
for the image in the K3s containerd image store. If the image is not present but
the saved archive exists, it imports the archive using `k3s ctr`. If neither
exists, and the SAP media and Podman are available, it builds the image and
then imports it.

The ASE workload itself runs under Kubernetes/K3s using containerd. Podman is
not used to run the deployed database workload.

## 6. SAP licensing and passwords

Review the SAP response file at `db-platform/sybase/image/response-file.txt`
and ensure its licence settings comply with your SAP agreement. The default
sandbox configuration does not install a licence key. Set your own
`SYBASE_PASSWORD` before any shared or non-local use; do not use a development
or example password in a customer environment.

## 7. Keep the image private

The built image contains SAP software. Store it only in locations permitted by
your SAP licence. Do not publish it to a public registry or include it in a
RunShore distribution archive. The release contains instructions and scripts
only; the installer media and resulting image remain customer-supplied assets.
