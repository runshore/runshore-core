# New Relic Database Support

## Supported

- PostgreSQL (nri-postgresql)
- MySQL (nri-mysql)
- MongoDB (nri-mongodb)

## Unsupported

- Sybase ASE

Reason:

The New Relic Infrastructure Bundle contains:

- nri-postgresql
- nri-mysql
- nri-mongodb

but does not contain:

- nri-sybase
- nri-ase
- nri-sapase

Sybase observability is provided through:

- PMM
- Splunk
- Assessment evidence collection
- Native ASE monitoring
