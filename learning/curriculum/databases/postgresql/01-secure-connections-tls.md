---
title: Secure database connections (TLS)
level: intermediate
minutes: 35
summary: Encrypt every connection to a database, check that it really is encrypted, and know what certificate verification adds - PostgreSQL first, with the MySQL equivalents.
objectives:
  - Explain the three things TLS can give a database connection, and which settings give which
  - Require TLS from the client (sslmode, ssl-mode) and from the server (hostssl, require_secure_transport)
  - Prove that a live connection is encrypted, from inside the database
  - Explain how RunShore connects to customer and demo databases, and what is still to come
prerequisites:
  - Safe, idempotent scripts
references:
  - title: PostgreSQL - SSL Support (libpq, sslmode)
    owner: PostgreSQL Global Development Group
    url: https://www.postgresql.org/docs/current/libpq-ssl.html
  - title: PostgreSQL - Secure TCP/IP Connections with SSL
    owner: PostgreSQL Global Development Group
    url: https://www.postgresql.org/docs/current/ssl-tcp.html
  - title: PostgreSQL - The pg_hba.conf File
    owner: PostgreSQL Global Development Group
    url: https://www.postgresql.org/docs/current/auth-pg-hba-conf.html
  - title: MySQL 8.4 - Using Encrypted Connections
    owner: Oracle
    url: https://dev.mysql.com/doc/refman/8.4/en/encrypted-connections.html
  - title: MySQL 8.4 - Configuring MySQL to Use Encrypted Connections
    owner: Oracle
    url: https://dev.mysql.com/doc/refman/8.4/en/using-encrypted-connections.html
---

# Secure database connections (TLS)

## Why it matters

A database connection carries the password at login and then every query and every row that comes back. Without encryption, anyone who can see the network traffic - a shared Wi-Fi, a misconfigured switch, a compromised host on the same subnet - can read all of it. **TLS** (Transport Layer Security; databases often still call it "SSL") wraps the connection so that only the two ends can read it.

TLS can give a connection three different things. It helps to keep them apart, because each is switched on by a different setting:

| What you get | What it stops | Needs |
|---|---|---|
| **Encryption** | Someone reading the traffic | The server has a certificate and key; the client asks for TLS |
| **Server verification** | Someone pretending to be the database (a "man in the middle") | The client trusts the certificate authority (CA) that signed the server's certificate, and checks the name |
| **Client verification** | Someone logging in without being allowed to | The server checks a certificate the client presents (optional; most setups use a password over the encrypted connection instead) |

A connection can be encrypted but not verified: nobody can read it, but you have not proved who is at the other end. That is better than plain text, and it is a common first step, but it is not the end state.

## PostgreSQL: the client side

The client decides how insistent to be with the `sslmode` connection parameter. In plain words:

| sslmode | Encrypted? | Server proven? | Use it when |
|---|---|---|---|
| `disable` | Never | No | Never, over a network |
| `allow`, `prefer` | Only if the server offers it | No | Avoid: a server (or an attacker) that offers no TLS gets a plain-text connection without complaint. `prefer` is the default |
| `require` | Always - fails if the server has no TLS | No | Encryption is mandatory, but you have no CA to check against yet |
| `verify-ca` | Always | The certificate was signed by a CA you trust | You have the CA certificate |
| `verify-full` | Always | As `verify-ca`, and the host name you connected to matches the certificate | The goal for anything that matters |

```bash
# Read-only: connect with TLS required, then ask the server how this session is protected.
psql "host=db.example.internal port=5432 dbname=appdb user=report_reader sslmode=require" \
  -c "SELECT ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid();"
```

With `sslmode=verify-full`, add `sslrootcert=/path/to/ca.crt` (the CA's certificate, never its private key). If the name or the chain does not match, the connection fails before the password is sent.

## PostgreSQL: the server side

1. **Switch TLS on.** In `postgresql.conf`: `ssl = on`, with `ssl_cert_file` and `ssl_key_file` pointing at the server's certificate and private key. The key must be readable only by the PostgreSQL service account. Many Linux packages (Ubuntu's included) switch this on by default with a self-signed certificate: enough for encryption, not for verification.
2. **Refuse plain-text logins from the network.** In `pg_hba.conf`, a `host` line accepts TCP connections with or without TLS; a **`hostssl`** line accepts only encrypted ones. A line such as `hostssl all all 10.20.0.0/16 scram-sha-256` lets that network in only over TLS, with SCRAM password checking. The first line that matches a connection decides, so place it before any broader `host` line.
3. **Reload.** `pg_hba.conf` changes need a reload; changing `ssl` or the certificate files needs a reload or restart, depending on the version.

```sql
-- Read-only: which sessions are encrypted right now? (needs pg_monitor or superuser to see other sessions)
SELECT a.usename, a.client_addr, s.ssl, s.version
FROM pg_stat_activity a JOIN pg_stat_ssl s ON s.pid = a.pid
WHERE a.backend_type = 'client backend';
```

## MySQL: the same ideas, different names

| Idea | PostgreSQL | MySQL 8.4 |
|---|---|---|
| Client insists on TLS | `sslmode=require` | `--ssl-mode=REQUIRED` |
| Client also proves the server | `verify-ca` / `verify-full` | `VERIFY_CA` / `VERIFY_IDENTITY` (with `--ssl-ca`) |
| Server refuses plain text | `hostssl` lines in `pg_hba.conf` | `require_secure_transport = ON` |
| Is this session encrypted? | `pg_stat_ssl` | `SHOW SESSION STATUS LIKE 'Ssl_cipher'` (empty = not encrypted) |

MySQL's default client mode tries TLS when the server supports it, which - like PostgreSQL's `prefer` - quietly falls back to plain text if it is not offered. Ask for `REQUIRED` explicitly.

## In RunShore

What the repository shows today (verify against the files; they are the source of truth):

- **PostgreSQL adapter** - `observability/pmm/registration/remote/postgresql/customer_db.sh`. Every connection RunShore makes uses `sslmode=require`. Test then reads `pg_stat_ssl` for its own session and fails with a "TLS" reason if the connection is not encrypted, or if the server does not offer TLS at all. The server's certificate is **not verified yet** (no CA is supplied): Test says so with a warning. PMM is registered with its TLS options when the PMM version offers them.
- **Password handling** - the adapter passes the password to `psql` on standard input, never as a command-line argument, and every quoted value in a statement is shown as `'?'`, so no real value leaves the database.
- **MySQL adapter** - `observability/pmm/registration/remote/mysql/customer_db.sh` uses TLS when the server offers it but does not yet require it. Requiring it, as for PostgreSQL, is the planned next change (the consistency rule: the same security for every engine).
- **Customer prerequisites** - the customer switches TLS on and creates a read-only account; RunShore never changes a customer's server. The lab script that plays a customer on the Windows laptop adds a `hostssl` line, so its PostgreSQL accepts network connections only over TLS (`tools/environments/runshore-customer-site-expose.sh`).

Suggestion (not built yet): store a CA certificate per database and move to `verify-full` / `VERIFY_IDENTITY`, so RunShore also proves it is talking to the right server.

## Quiz

### A client uses sslmode=prefer and the server has TLS switched off. What happens?
- [ ] The connection fails, so nothing is sent in plain text
- [x] The connection succeeds without encryption, and the password and data cross the network readable
- [ ] The client switches to verify-ca automatically
Explanation: prefer only uses TLS when it is offered. Without it the client connects in plain text and gives no error, which is why require (or verify-full) should be set explicitly.

### Which setting makes a PostgreSQL server refuse unencrypted logins from the network?
- [ ] ssl = on in postgresql.conf
- [x] A hostssl line in pg_hba.conf, with no host line that would also match those connections
- [ ] password_encryption = scram-sha-256
Explanation: ssl = on only makes TLS available. hostssl lines are what restrict network logins to encrypted connections; a broader host line that matches first would still let plain-text connections in.

### What does sslmode=require give you that verify-full does not, and what does it lack?
- [ ] It is stronger than verify-full because it needs no certificate
- [ ] It verifies the server's name but not its certificate chain
- [x] It guarantees encryption, but does not prove which server you are talking to
Explanation: require insists on encryption and fails if TLS is missing, but it does not check the server's certificate. verify-full adds proof of identity: a trusted CA and a matching host name.

## Exercises

### E1. Prove a connection is encrypted
Kind: read-only
On a PostgreSQL you are allowed to use (a test or demo database), connect with `sslmode=require` and run the `pg_stat_ssl` query from this lesson for your own session. Write down the TLS version and cipher. Then try the same connection with `sslmode=disable` and run it again: what changes, and would the server accept that second connection if its pg_hba.conf had only hostssl lines for your network?
Good answer: With require, ssl is true and a version such as TLSv1.3 with a cipher is shown. With disable, ssl is false (or the connection is refused). If the only lines matching the client's address are hostssl, the server refuses the disable connection with a "no pg_hba.conf entry ... no encryption" error, which proves the server enforces TLS rather than the client choosing it. The learner should not change any server setting for this exercise.

### E2. Plan the move from require to verify-full
Kind: configuration
Without changing anything yet, list what you would need to move a client from `sslmode=require` to `verify-full` for one database: which file the client needs, what must be true of the server's certificate, and how you would test it safely before switching.
Good answer: The client needs the CA certificate that signed the server's certificate (not the server's key, and not the CA's key), supplied with sslrootcert. The server certificate must name the host the client connects to (in the Subject Alternative Name, or the Common Name for older certificates). Test with a one-off psql connection using verify-full and the CA file; only switch the application or monitoring tool once that succeeds. A self-signed certificate made by a package install usually fails verify-full until the server gets a certificate from a CA the client trusts.
