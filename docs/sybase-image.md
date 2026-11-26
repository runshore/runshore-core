# Sybase (SAP ASE) image

The platform can assess SAP ASE (Sybase) as a migration source, but it does
**not** ship SAP ASE. SAP ASE is commercial SAP software: the release contains
only the scripts that build a container image from **your own** SAP installer.
Until that image exists on your machine, the Sybase DEPLOY cannot run. MySQL,
PostgreSQL and MongoDB are not affected.

## 1. Get the installer from SAP

You need the SAP ASE installation archive for **Linux on x86-64**:

    ASE_Suite.linuxamd64.tgz

Download it from SAP with your organisation's SAP account and licence
(SAP for Me / SAP Software Download Center). If you are not sure your licence
covers SAP ASE, or which edition to use for a test environment, ask your SAP
account team.

The platform was built and tested with an SAP ASE 16 Linux build that installs
into `/opt/sap/ASE-16_1`. Other builds may need changes to the response file.

## 2. Put it where the build looks for it

The easiest way: in **setup** (or **ADMIN** in the platform), set
**"SAP ASE Installer Folder"** to the folder that holds the archive. The next
Sybase DEPLOY builds the image from it automatically (Docker and Kubernetes).
Saving checks that `ASE_Suite.linuxamd64.tgz` is really in that folder.

Other ways:


The simplest place is inside the platform folder (git ignores it):

    software/sybase/media/ASE_Suite.linuxamd64.tgz

Or keep it anywhere and point `SYBASE_ASE_MEDIA` at the folder that contains it:

    export SYBASE_ASE_MEDIA=/path/to/folder-with-the-archive

The build looks in `SYBASE_ASE_MEDIA` first, then `software/sybase/media/`.

Keep the installer out of the repository: never commit it.

## 3. Build the image

Docker must be running. On Apple Silicon the image is x86-64 and runs under
emulation, which is slower.

    bash db-platform/sybase/image/build.sh

The build:

1. builds a base image (Rocky Linux 9 plus the libraries SAP ASE needs),
2. checks the installer archive's SHA-256: if you set `SYBASE_ASE_SHA256` to the
   checksum SAP publishes for your download, it must match; otherwise a build
   other than the one this platform was tested with gives a warning and the
   build continues,
3. installs SAP ASE silently with `db-platform/sybase/image/response-file.txt`,
4. starts ASE once to check it works,
5. saves the result as the image **`sybase-ase-installed:latest`**, and a copy at
   `software/sybase/images/sybase-ase-installed.tar` (+ `.sha256`).

It can take a while. The full log is in
`db-platform/sybase/runtime/logs/build_image_<time>.log`. If the build fails,
the build container `sybase-ase-image-builder` is kept so it can be inspected:
`docker exec -it sybase-ase-image-builder bash`.

### Licence settings in the response file

`response-file.txt` installs with:

    SYBASE_PRODUCT_LICENSE_TYPE=license
    SYSAM_LICENSE_SOURCE=proceed_without_license

that is, no licence key is installed into the image. Check that this matches
your SAP licence terms; if you have a licence file or licence server, change the
`SYSAM_*` settings before building.

## 4. Check the image

    docker image inspect sybase-ase-installed:latest --format '{{.Id}} {{.Size}}'

## 5. How DEPLOY uses it

- **Docker scope:** the Sybase deploy uses `sybase-ase-installed:latest` from
  your local Docker.
- **Kubernetes scope (minikube):** if the image is missing, the deploy runs
  `build.sh` itself; it then loads the image into minikube
  (`minikube image load`).
- **Cloud scopes:** put the image in your organisation's **private** registry
  and set `SYBASE_IMAGE` to its full name.

To reuse a saved copy on another machine instead of rebuilding:

    docker load -i software/sybase/images/sybase-ase-installed.tar

## 6. Do not share the image

The image contains SAP software. Do not push it to a public registry or hand it
to anyone outside your SAP licence. Keep `software/` out of git (it is ignored)
and out of release packages.

## 7. Passwords

The deploy uses `SYBASE_USER` (default `sa`) and `SYBASE_PASSWORD`. The built-in
default password is for a local sandbox only: set your own `SYBASE_PASSWORD`
before any shared or non-local use.
