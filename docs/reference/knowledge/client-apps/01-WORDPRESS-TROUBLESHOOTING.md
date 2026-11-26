# WordPress + RunShore MySQL/PXC — Troubleshooting and Solutions

**Tags:** `wordpress` `mysql` `pxc` `haproxy` `wp-config.php` `php` `3307` `8088` `minikube`  
**Evidence window:** earlier manual setup through 6 November 2026

## 1. Working design

- WordPress release observed: 7.1.4.
- Local PHP runtime observed: PHP 8.4.8, with `mysqli` and `pdo_mysql` available.
- RunShore database: MySQL / Percona XtraDB Cluster (PXC).
- Kubernetes namespace: `mysql`.
- HAProxy Service: `pxc-db-haproxy`, port 3306.
- WordPress database: `wordpress_demo`.
- WordPress database user: `wordpress_demo`.
- Mac-side database endpoint: `127.0.0.1:3307`.
- PHP development server: `127.0.0.1:8088`.
- WordPress URL used in the demonstration: `http://127.0.0.1:8088/`.

The WordPress database connection from the Mac must use the forwarded local endpoint (`127.0.0.1:3307`), not a Kubernetes-only DNS name.

## 2. Problem: WordPress cannot connect when the MySQL platform is not deployed

**Symptom:** WordPress starts but cannot establish its database connection, or a setup script stops because the MySQL service is absent.

**Cause:** WordPress depends on the RunShore PXC deployment. There was a point during the demonstration when MySQL was not deployed; WordPress could not run until the database service was deployed again.

**Solution:**

1. Check the Minikube context and MySQL namespace.
2. Confirm the HAProxy service and PXC pod exist and the pod is Ready.
3. Deploy MySQL through the RunShore database workflow if it is absent; wait for Ready.
4. Start WordPress through the central launcher or the current WordPress setup script.

Useful checks:

```bash
kubectl --context minikube get svc -n mysql pxc-db-haproxy
kubectl --context minikube get pods -n mysql -o wide
kubectl --context minikube wait --for=condition=Ready pod/pxc-db-pxc-0 -n mysql --timeout=60s
```

**Verification:** the expected service is present, the database pod is Ready, the local forward listens on port 3307, and WordPress returns a successful HTTP response.

**Do not:** troubleshoot PHP or change `wp-config.php` as the first response when the backing MySQL service is simply unavailable.

## 3. Problem: the Mac-side MySQL port-forward stops after a pod restart

**Symptom:** WordPress worked and then stopped connecting after MySQL/PXC pods restarted.

**Cause:** an unmanaged `kubectl port-forward` is tied to its target and can terminate when the pod changes. This was observed during the earlier demonstration.

**Solution:** use the RunShore forwarding keeper and the central launcher. The WordPress forward is:

`127.0.0.1:3307` → `svc/pxc-db-haproxy` port 3306, namespace `mysql`.

The launcher/keeper keeps the forward under supervision rather than requiring a manually started terminal process. Avoid starting another forward if port 3307 is already held by the correct process.

**Verification:**

```bash
lsof -nP -iTCP:3307 -sTCP:LISTEN
bash tools/client-apps/runshore_apps.sh status wordpress
```

Inspect `~/.runshore-apps/wordpress-db-forward.log` when the expected forward does not come up.

## 4. Problem: database host or credentials in `wp-config.php` do not match the RunShore endpoint

**Symptom:** the WordPress installer reports a database connection error even though the PXC database is available.

**Cause:** WordPress runs on the Mac while MySQL runs in Minikube. The local forwarded endpoint is the correct host/port pair for the Mac-hosted PHP process.

**Solution:** use these settings in `wp-config.php`:

```php
define('DB_NAME', 'wordpress_demo');
define('DB_USER', 'wordpress_demo');
define('DB_PASSWORD', '<stored application password>');
define('DB_HOST', '127.0.0.1:3307');
```

The placeholder is explanatory only. Never copy a real password into documentation, Ask AI or chat logs.

Back up `wp-config.php` before editing it. The current setup approach updates only the four database constants and preserves the remaining WordPress configuration. It protects the live file with mode `600`.

**Verification:** authenticate as the application user through the forwarded endpoint and check that `SELECT DATABASE()` returns `wordpress_demo`. Do not test only as MySQL root; the WordPress application uses its own least-privilege account.

## 5. Problem: manual database setup is not safely repeatable

**Symptom:** re-running hand-written SQL can fail because the database or user already exists, or the script can accidentally change application state without a clear plan.

**Cause:** the original manual proof-of-concept used ordinary `CREATE DATABASE` / `CREATE USER` statements and was not designed for repeated execution.

**Solution:** the automated setup pattern is idempotent:

- `CREATE DATABASE IF NOT EXISTS wordpress_demo` with `utf8mb4` / `utf8mb4_unicode_ci`.
- `CREATE USER IF NOT EXISTS` followed by an intentional `ALTER USER` to align the password with the application configuration.
- Grant privileges only on `wordpress_demo.*` to `wordpress_demo`.
- Verify authentication as `wordpress_demo`.
- Do not drop existing WordPress tables.

The current setup script generates an application password and updates `wp-config.php` to match. The credential is kept out of terminal output and is not written to Ask AI material.

**Verification:** log in as the WordPress database user and query the selected database; confirm the WordPress site still reads existing records.

## 6. Problem: WordPress configuration changes could destroy unrelated settings or secrets

**Symptom:** a setup script rewrites the whole `wp-config.php` file or replaces salts and other constants while only the database connection needs changing.

**Solution:** create a timestamped copy of `wp-config.php` before editing. Change only `DB_NAME`, `DB_USER`, `DB_PASSWORD` and `DB_HOST`. Preserve WordPress salts and unrelated constants. Restrict permissions on the file and backup to owner-only access (`600`).

The setup scripts use a guarded update that stops if a database constant cannot be found exactly once. This is safer than silently adding duplicate definitions.

## 7. Problem: administrator provisioning is repeated or unsafe

**Solution:** the newer setup design provisions the named RunShore demonstration administrator idempotently:

- Run WordPress core installation only when the site is not installed.
- If the named administrator exists, update its credentials/email and enforce the administrator role.
- If it does not exist on an already-installed site, create it.
- Verify `manage_options` capability.
- Ask for the password interactively, confirm it, and do not save it in the setup script.

Do not rerun WordPress installation against an existing live site as a way to fix a database connectivity problem.

## 8. Problem: WordPress starts but is not independently verified

**Required verification sequence:**

1. Confirm the database service and port-forward are available.
2. Confirm the PHP server is listening on `127.0.0.1:8088`.
3. Check the HTTP response from `http://127.0.0.1:8088/`.
4. Publish a demonstration page from wp-admin.
5. Verify the corresponding row exists in `wordpress_demo.wp_posts` using MySQL Workbench or a database-side query.

**Evidence already recorded:** a page titled `RunShore MySQL Connectivity Test` was published, and the corresponding `wp_posts` row was found independently in Workbench. This proves an application write was persisted. A New Relic dashboard screenshot was also captured, but no performance interpretation was established.

**Limitations:** this evidence does not prove PXC failover behaviour, benchmark performance or repeated end-to-end setup safety. Those require separate tests.

## 9. Security issue: an old WordPress test document contained a database password

An earlier note identified a plain-text database password in `WORDPRESS-TEST.docx`.

**Required action:** redact the password before that document is shared or ingested into Ask AI. If the document has already been shared outside the intended secure audience, rotate the affected database password and update `wp-config.php` accordingly.

Never upload the original unredacted test document or `.env`/secret files into a knowledge space.

## 10. WordPress troubleshooting checklist

- [ ] Minikube context is `minikube`.
- [ ] `pxc-db-haproxy` exists in namespace `mysql`.
- [ ] PXC pod is Ready.
- [ ] Port 3307 is held by the expected RunShore forward.
- [ ] Database `wordpress_demo` exists.
- [ ] User `wordpress_demo` can authenticate to that database.
- [ ] `wp-config.php` uses `127.0.0.1:3307` and has protected permissions.
- [ ] PHP has `mysqli` and `pdo_mysql`.
- [ ] PHP server responds at `http://127.0.0.1:8088/`.
- [ ] A new page write is visible in `wp_posts`.
- [ ] No secret is present in logs, screenshots or Ask AI documents.

## 11. Evidence and provenance

This article is based on WordPress connection notes and terminal output dated 4–6 November 2026, the WordPress setup script, the client-app launcher design, and the recorded database-side verification of the published test page. Historical folder locations may differ after the client-app directory refactor; use the active `tools/client-apps/runshore_apps.sh` as the path authority.
