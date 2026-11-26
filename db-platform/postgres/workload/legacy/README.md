# Legacy Workload Files

This directory preserves workload implementation material that existed before
the runtime-specific workload layout was introduced.

Database: postgres

The stable platform contract remains:

- ../start.sh
- ../stop.sh
- ../status.sh

Runtime implementations will be rebuilt under:

- ../docker/
- ../kubernetes/
