# Ownership and permissions (RunShore 2)

Status: in force from RunShore 2.0.0-dev (26 Nov 2026). Code: `ui/backend/routes/db_permissions.go`.

## Rule

**Who owns a database decides what RunShore may do to it.** The backend checks this on every database action; the screen only shows what the backend already allows. Anything not in the table below is refused (deny by default).

| Owner | Shown as | Allowed actions |
|---|---|---|
| `customer` | **LIVE** | test, register, unregister, discover, activity, assess, monitor (read-only) |
| `runshore` | **DEMO** | the above, plus workload, failover, pitr, deploy, destroy |
| anything else | (none) | nothing: every action is refused with "unknown owner" |

## Three separate attributes

| Attribute | Values | What it does |
|---|---|---|
| **Owner** | `customer`, `runshore` | decides the allowed actions (table above) |
| **Environment** | `production`, `staging`, `test`, `development`, or empty | a label for reports only; it **never** unlocks an action. A customer's test database stays read-only |
| **Context** | `LIVE`, `DEMO` | derived from the owner; shown on screen and in reports, never stored separately |

Why separate (from the architecture review, 26 Nov 2026): a customer's development database is still the customer's. Labelling it "DEMO" or "test" must never make it writable.

## Rules carried by the code

- **Default owner is `customer`.** A database added without an owner, and any record saved before owners existed, is customer-owned, so read-only. The safe default.
- **The owner cannot be changed by an edit.** The edit request has no owner field; an `"owner"` sent in a PUT is ignored. To change ownership, remove the database and add it again (a deliberate act).
- **Unknown owner = no actions.** A damaged or hand-edited record refuses everything.
- **Customer Integration routes** additionally allow only their read-only actions (`customerDBActions`), so a workload or destroy request on a customer database is refused twice.
- **Load tests on a customer's own test system** are a separate, explicitly approved exercise for later, never an Environment label.

## Tests

`observe_customer_databases_store_test.go`: `TestDBPermissionsDenyByDefault`, `TestDBPermissionsCustomerNeverChanged`, `TestDBPermissionsRunShoreOwner`, `TestCustomerDBOwnerDefaultAndValidation`, `TestCustomerDBEditCannotChangeOwner`.
`observe_customer_databases_test.go` (HTTP): `TestCustomerDBListShowsOwnerAndContext`, `TestCustomerDBActionRefusedForUnknownOwner`, `TestCustomerDBEditEndpointKeepsOwner`.

## Next

1. One database list holding demo (`runshore`) and customer databases, with the LIVE/DEMO label on screen and in reports.
2. Workload, Failover/PITR tabs on DEMO databases, calling the same permission check.
3. User roles and audit records when RunShore has more than one user.
