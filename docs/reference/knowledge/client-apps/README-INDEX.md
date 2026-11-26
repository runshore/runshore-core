# RunShore Client Application Troubleshooting — Ask AI Knowledge Pack

**Knowledge pack version:** 1.0  
**Evidence window:** 3–6 November 2026  
**Applications:** WordPress, IDURAR ERP/CRM, Django Customer Orders, Spring Boot Customer Orders on SAP ASE (added 9 November 2026)  
**Environment:** macOS workstation + Minikube/Kubernetes + RunShore-managed database services

## Purpose

This collection records the troubleshooting findings, repairs, verification evidence and remaining caveats from the RunShore client-application integration work. It is written for retrieval by RunShore **Ask AI**. Each application has a separate article so retrieval can select the narrowest relevant source.

## Files in this knowledge pack

| File | Use it when the question concerns |
|---|---|
| `00-RUNSHORE-CLIENT-APP-CONTEXT.md` | Shared architecture, launcher, ports, paths, logs, safety rules |
| `01-WORDPRESS-TROUBLESHOOTING.md` | WordPress + MySQL/PXC + PHP local server |
| `02-IDURAR-TROUBLESHOOTING.md` | IDURAR + MongoDB/PSMDB + Node/npm + failover-aware forwarding |
| `03-DJANGO-POSTGRESQL-PMM-TROUBLESHOOTING.md` | Django + PostgreSQL/CNPG + workload + PMM/QAN |
| `05-SYBASE-JAVA-SPRING-ASE-TROUBLESHOOTING.md` | Spring Boot Customer Orders + SAP ASE (Sybase) + relay + deploy.sh/teardown.sh |
| `04-ASK-AI-RETRIEVAL-GUIDANCE.md` | Instructions for Ask AI to answer from these documents safely |

## Retrieval hints

- Search `WordPress`, `wp-config.php`, `wordpress_demo`, `3307`, `8088`, `PXC`, or `pxc-db-haproxy` → retrieve the WordPress article.
- Search `IDURAR`, `MongoDB`, `PSMDB`, `mongosh`, `ECONNREFUSED`, `27018`, `Node 20.9.0`, or `npm 10.2.4` → retrieve the IDURAR article.
- Search `Django`, `CustomerOrder`, `RS-WORKLOAD`, `5433`, `pg_stat_statements`, `PMM`, `QAN`, or `postgresql_pgstatements_agent` → retrieve the Django article.
- Search `Sybase`, `ASE`, `Spring Boot`, `sybasejava`, `runshore_workload`, `8082`, `15000`, `runshore-app-ase-relay`, `Msg 10330`, or `@@identity` → retrieve the Sybase Java article.
- Search `runshore_apps.sh`, `keep_forwarding.sh`, `Minikube`, or `client apps` → retrieve the shared context article.

## Evidence labels

The articles use these labels:

- **CONFIRMED — RESOLVED:** the output or subsequent successful run demonstrated the repair.
- **CONFIRMED — DIAGNOSED:** the symptom and underlying condition were established, but a full end-to-end fix was not evidenced.
- **UNRESOLVED / RECHECK:** the evidence conflicts or does not prove the final state. Ask AI must not claim it is resolved.
- **DESIGN RULE:** a constraint that future troubleshooting and scripts must preserve.

## Scope and accuracy

This pack records the state demonstrated in the conversation and retrieved project notes. It is not a claim that every application feature, failover case, performance characteristic or cloud deployment has been tested. Do not infer successful testing from the existence of a script alone.

## Important confidentiality warning

Do not ingest `.env` files, Kubernetes Secret exports, raw credential-bearing logs, unredacted screenshots, or the old `WORDPRESS-TEST.docx` into an Ask AI knowledge space. A previous WordPress test document was noted as containing a database password in clear text. Remove the password and rotate it if that document has been shared beyond its intended secure location.
