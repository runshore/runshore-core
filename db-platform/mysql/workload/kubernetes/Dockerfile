FROM rockylinux:9 AS builder

COPY vendor/sysbench-1.0.20.tar.gz /tmp/sysbench.tar.gz

RUN dnf -y install dnf-plugins-core which \
    && dnf config-manager --set-enabled crb \
    && dnf -y install \
        gcc \
        gcc-c++ \
        make \
        autoconf \
        automake \
        libtool \
        pkgconfig \
        mariadb-devel \
        openssl-devel \
        tar \
        gzip \
    && dnf clean all \
    && mkdir -p /tmp/sysbench \
    && tar -xzf /tmp/sysbench.tar.gz \
        -C /tmp/sysbench \
        --strip-components=1 \
    && cd /tmp/sysbench \
    && autoreconf -fi \
    && ./configure \
        --with-mysql \
        --without-pgsql \
    && make -j"$(getconf _NPROCESSORS_ONLN)" \
    && make install \
    && sysbench --version

FROM docker.io/library/percona:8.0

COPY --from=builder /usr/local/bin/sysbench /usr/local/bin/sysbench
COPY --from=builder /usr/local/share/sysbench /usr/local/share/sysbench
COPY --from=builder /usr/lib64/libmariadb.so.3 /usr/lib64/libmariadb.so.3
COPY --from=builder /usr/lib64/libmariadb.so /usr/lib64/libmariadb.so
COPY --from=builder /usr/lib64/mariadb/plugin /usr/lib64/mariadb/plugin

RUN ldconfig -n /usr/lib64 && sysbench --version

WORKDIR /workload

ENTRYPOINT ["/usr/local/bin/sysbench"]
