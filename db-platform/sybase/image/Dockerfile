FROM rockylinux:9

###############################################################################
# SAP ASE 16 Legacy Runtime Base
#
# Purpose:
#   Provides the operating-system dependencies required to install and run
#   the preserved SAP ASE 16 migration-source runtime.
#
# ASE itself is installed by build.sh because the proprietary installation
# media is deliberately not embedded in the repository or Docker build
# context.
###############################################################################

RUN dnf install -y \
        hostname \
        which \
        tar \
        gzip \
        procps-ng \
        net-tools \
        iproute \
        libnsl \
        libaio \
        glibc \
        libXtst \
        java-11-openjdk \
        shadow-utils \
    && dnf clean all \
    && rm -rf /var/cache/dnf

###############################################################################
# SYBASE USER
###############################################################################

RUN groupadd --gid 1000 sybase \
    && useradd \
        --uid 1000 \
        --gid sybase \
        --create-home \
        --shell /bin/bash \
        sybase

###############################################################################
# FILESYSTEM
###############################################################################

RUN mkdir -p \
        /opt/sap \
        /opt/sap/data \
        /opt/install \
    && chown -R sybase:sybase \
        /opt/sap \
        /opt/install

WORKDIR /opt/install

CMD ["/bin/bash"]
