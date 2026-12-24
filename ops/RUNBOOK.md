# Runbook — audit_trail append-only + redaction (20261224180000)

Operational notes for the migration in `supabase/migrations/20261224180000_audit_trail_append_only_and_redaction.sql`.
Everything here was measured on a local restore of the 24 Dec 2026 03:37 export, never on the published
database.

## What the guard protects, and what it does not

The append-only guard gives `public.audit_trail` **one delete path for non-owner roles**. Every non-owner
role is refused at the trigger, and the only way through is `public.purge_old_audit_records()`, run by a
session that is either the table owner or a member of `nazra_retention`.

This is **not an absolute guarantee**. The guard does not protect against the table owner role, and it
cannot: the owner can drop the trigger. If an operational path runs with owner privileges, that path can
delete audit rows. The mitigation in this package is to keep the running paths off the owner role, which
is what `nazra_retention` is for. The ideal shape — a table owner that cannot log in at all — is recorded
as a follow-up, not done here, because changing table ownership on the published database is a large
intervention.

Same limit for updates: an `UPDATE` is refused for every role except the table owner.

## Roles

| role | what it is | what it may do |
| --- | --- | --- |
| table owner (`postgres` on this stack) | owns `audit_trail` and `purge_old_audit_records()` | everything; the guard does not stop it |
| `nazra_retention` | `NOLOGIN NOINHERIT`, created by the migration | `EXECUTE` on `purge_old_audit_records()` only; **no** privilege of any kind on `audit_trail` |
| `authenticated` / `anon` | client roles | `SELECT` only, through the tenant-scoped + admin-only read policies |
| `service_role` | server-side application identity | no write privilege on `audit_trail`, no `EXECUTE` on the retention function |

Grant `nazra_retention` to the login role the schedule actually connects as:

```sql
grant nazra_retention to <scheduler_login_role>;
```

Granting it to a client role hands that role the retention capability, so do not.

## Retention

- Window: **365 days** in this package (the published body used 180).
- Run as: a session that is the table owner or a member of `nazra_retention`. Nothing else can run it —
  `EXECUTE` is revoked from `authenticated`, `anon`, `service_role` and `PUBLIC`, so a call from those
  fails loudly instead of silently deleting nothing.
- `pg_cron` is **not verified** in this package. If the schedule runs as a role other than the two above,
  it needs `nazra_retention` granted, or the run is a no-op.

## Order of application

Apply this package **before** the `activity_logs` append-only package. Nothing in the migration
touches `activity_logs`, and the verify script no longer clears rows there (check 13 builds its own
isolated tenant), so the order matters only for the two guards coexisting: the audit guard has to be
in place first, and the activity_logs guard must not be applied while an audit deployment is still
in flight.

## What the redaction map covers

The map and every check on it work on **top-level keys only**. A sensitive value nested inside an
object or an array under another key is not redacted and not detected. That is a known limit, stated
here rather than implied away.

## Verifying

```sh
psql -X -v ON_ERROR_STOP=1 -f ops/verify/20261224180000_audit_check.sql
```

The script refuses to run over TCP unless `nazra.verify_local = 'on'`, and refuses a database named
`postgres`. It runs every check inside one transaction and rolls it back. It needs to connect as the table
owner, because checks 6, 7, 8b and 17 create temporary roles (`verify_svc`, `verify_authn`, `verify_ret`,
`verify_intruder`) and use `SET SESSION AUTHORIZATION` to reproduce sessions that are not the owner.
Those roles vanish with the rollback.

It prints one PASS/FAIL line per check and fails loudly on the first FAIL. It logs counts, never row
identifiers.

## Rolling back

```sh
psql -X -v ON_ERROR_STOP=1 -f ops/rollback/20261224180000_audit_trail_append_only_and_redaction_rollback.sql
```

Drops the triggers and functions, restores the 180-day retention body and the client DELETE policy on
`tenants`, and drops `nazra_retention`. It does not restore write privileges on `audit_trail`, and it does
not un-redact historical rows — masked values are gone.

## Not covered by this package

- The application test suite: not run (no checkout of the repository here).
- `TRUNCATE public.tenants CASCADE`: not run.
- `pg_cron` scheduling: not verified.
- `activity_logs`: untouched, separate package. Apply this package **before** the `activity_logs`
  append-only guard, or check 13 skips itself with a printed reason (its cleanup deletes `activity_logs`
  rows inside the transaction).

## Known defects recorded, not fixed here

- `public.toggle_tenant_status()` cannot run as published: it calls `is_platform_admin()` with no
  argument while the deployed signature is `is_platform_admin(_user_id uuid)`, and it flips
  `tenants.is_active`, which no policy and no `get_current_tenant()` reads.
- Table ownership is the weak point described above; a `NOLOGIN` owner role is the follow-up.
