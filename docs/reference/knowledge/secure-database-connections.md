# Secure database connections (TLS) - how RunShore connects

Written 26 November 2026. Labels: **Verified** = seen working; **Design** = how it is built, not yet proven everywhere.
The lesson "Secure database connections (TLS)" (LEARN > Databases > PostgreSQL) teaches the general ideas;
this note is what RunShore itself does. The files named here are the source of truth: if they disagree with
this note, the files win and this note is out of date.

## Rule

Every connection RunShore makes to an application database must be encrypted (the user's requirement, 26 Nov 2026).
RunShore never changes a customer's server to achieve this: switching TLS on is a customer prerequisite.

## PostgreSQL (observability/pmm/registration/remote/postgresql/customer_db.sh)

- **Verified (test server, PostgreSQL 16):** every connection uses `sslmode=require`. Test reads `pg_stat_ssl` for its
  own session and reports the TLS version and cipher, for example "TLS: this connection is encrypted (TLSv1.3 ...)".
- **Verified:** a server with TLS off fails Test with a TLS reason ("server does not support SSL, but SSL was required").
- **Design:** the server's certificate is not verified yet (no CA stored per database). Test shows a WARN saying so.
  Planned: store a CA certificate per database and use `verify-full`.
- **Verified:** the password reaches psql on standard input, never on a command line; every quoted value in a
  statement is shown as '?', so passwords in CREATE ROLE statements and real data values never leave the database.
- **Design:** PMM is registered with `--tls --tls-skip-verify` when the PMM version offers them (encrypted, not verified).

## MySQL (observability/pmm/registration/remote/mysql/customer_db.sh)

- **Verified:** connections use TLS when the server offers it (Discover reports this_connection_tls; demo-mysql
  connected over TLS), but the adapter does not yet REQUIRE it. Planned next: require TLS for MySQL too
  (consistency rule), with a TLS failure class like PostgreSQL's.

## Customer prerequisites (the customer does these; RunShore does not)

TLS switched on; PostgreSQL: a `hostssl` pg_hba.conf line for RunShore's address; MySQL: optionally
`require_secure_transport = ON`; a read-only account (PostgreSQL: LOGIN and pg_monitor; MySQL: SELECT, PROCESS,
REPLICATION CLIENT, RELOAD); network access to the port; the connection details entered in LIVE > Databases.

## Lab only

In the isolated WSL lab, the PostgreSQL test instance was configured with a `hostssl` rule (`hostssl all all samenet scram-sha-256`) so network connections were accepted only over TLS. This is a lab-only setup step; customers configure their own database network and TLS policy.
