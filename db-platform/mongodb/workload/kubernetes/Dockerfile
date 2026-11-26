FROM eclipse-temurin:8-jre

COPY runtime/tools/ycsb-0.17.0 /opt/ycsb

COPY db-platform/mongodb/workload/docker/README_YCSB/workloada.properties \
     /workload/workloada.properties

RUN chmod +x /opt/ycsb/bin/ycsb.sh

WORKDIR /workload

ENTRYPOINT ["/opt/ycsb/bin/ycsb.sh"]
