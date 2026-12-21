# r5 phase 15: merge with the Lima dev line - two documents held

When r5 was merged with the Lima dev line (work/containerd-runtime plus the customer-support toolkit), two corpus documents had been extended by the dev line after the r4 package.
Scanned with the phase 1 rules (private path, LAN address, development-only command, secret-like text), they now contain development-only commands, so they are held like the other held files.
Their text is unchanged in the repository; only their manifest lines are commented out. They need a customer-safe version from the owner; no replacement text was written.

| File | Why |
|---|---|
| `docs/troubleshooting.md` | dev command x23 (lines 132,289,306,352,...) |
| `docs/sybase-image.md` | dev command x4 (lines 67,88,89,90) |

Evaluation cases marked "awaiting_source" because they need these documents (kept in the suite, not scored until a customer-safe version ships): retrieval-15 retrieval-16 retrieval-36 retrieval-37. Cases that also list docs/CLIENT_SETUP.md are not scored while they wait.

Note: docs/CLIENT_SETUP.md says "ASK AI knows it too" about docs/troubleshooting.md. That is not true while the file is held.
