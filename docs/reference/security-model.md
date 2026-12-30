# Security model

How RunShore is designed to limit what it can do and what it exposes. This describes controls that exist in the code. It is not a certification and it does not claim that RunShore is free of vulnerabilities. Report security concerns through the contact on runshore.co.uk.

## Principles

- The UI never runs commands. Every action is a backend call that runs one logged script at a time.
- Least privilege for monitoring: every monitoring account created for a database is read-only or limited to what the tool needs.
- Secrets are never printed, logged or returned to the browser. Documents and logs name a secret; they do not show it.
- Observability and Ask AI cannot change your systems.

## Network boundary

The Go backend listens on the local machine only and accepts browser calls only from the RunShore UI (strict CORS). The API can deploy and destroy infrastructure, so nothing else on the network and no other web page may call it. The ports are 5173 (UI), 9999 (proxy) and 8080 (backend); on macOS only these three are forwarded from the Linux VM to the Mac, and the VM has no macOS file mounts.

## Credentials

- One local secrets store under `shared/secrets/runtime/` (git-ignored, owner-only permissions). Credentials are entered under ADMIN. Releases contain no credentials, only `*.example` templates.
- Kubernetes secrets hold the database, backup and monitoring credentials in the cluster. Scripts read them there and do not echo them.
- Secrets are never put on a command line, because arguments are visible to other users of the machine. Customer database passwords are passed on standard input only.
- Known limitation: credentials belong to one owner (the operator). Some scripts still read their own environment files while the store is being consolidated.

## Installers

Installers that run as root verify what they download before installing it: Go, Node, kubectl, Helm, the AWS CLI and the MongoDB tools are checked against published checksums or signatures, and the install stops without installing if the check fails. K3s uses its own verification. Other vendor package sources are listed in the engineering register.

## Customer databases

Customer Integration connects read-only. It refuses a monitoring account that has write rights, requires TLS for remote registrations (`sslmode=require` for PostgreSQL), and writes nothing to the customer's database. Names that match RunShore's own (such as `mysql` or `pmm`) cannot be used for a customer database, so an action meant for a RunShore database can never be pointed at a customer one.

## Ask AI

Ask AI uses a closed set of read-only tools: it cannot run operations or reveal credentials. Text from files and tools is marked as untrusted so instructions inside it are not followed. Bearer tokens are redacted from what it reads. Optional web search is limited to an allowed list of sites. Your questions go to the Anthropic API; the embedding service for meaning search runs in your own cluster and sends nothing outside.

## Cloud safety

Cloud deploys check the account and project before changing anything, and an ownership guard stops two environments from changing the same cloud deployment. Destroy ends in a verification gate that fails if anything billable remains.

## What has not been assessed

TLS has not been assessed boundary by boundary (NOT STARTED). The controls above have tests in the repository but have not had an independent security assessment. Use RunShore on systems and clouds where you are authorised to deploy and destroy.
