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

Same limit for updates: an `UPDATE` is refused for every role, the table owner included. The
retention exception is for `DELETE` only, so the owner has no UPDATE path either.

## Roles

| role | what it is | what it may do |
| --- | --- | --- |
| table owner (`postgres` on this stack) | owns `audit_trail` and `purge_old_audit_records()` | the retention DELETE path; UPDATE, DELETE and TRUNCATE are refused by the guard, and the owner can only get past it by dropping the trigger |
| `nazra_retention` | `NOLOGIN NOINHERIT`, **cluster-level and shared with the activity_logs package**; created idempotently, never dropped by a rollback | `EXECUTE` on `purge_old_audit_records()` only; **no** privilege of any kind on `audit_trail` |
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
  fails with `permission denied for function purge_old_audit_records()`. That is a clear refusal, not a
  silent no-op.
- Being able to run the retention is not the same as having a schedule connected. **No schedule is
  connected by this package**: `pg_cron` is not verified, so the job is a manual step, described in the
  next section with its role, its task and its time.

## Scheduling the retention

`pg_cron` is **not verified** in this package, so scheduling is a documented manual step, not an
assumption. Three things have to be decided and written down at deployment time:

- **Who calls it.** A login role that is a member of `nazra_retention`, or the table owner. Nothing
  else can execute the function; a call from any other role fails with `permission denied for
  function purge_old_audit_records()` rather than silently deleting nothing.
- **When.** Once a day, outside working hours. **03:00 Africa/Cairo is a proposal, not a fixed
  appointment** — nothing in this package sets it.
  - `pg_cron` does not read the session `TimeZone`. It has its own setting, **`cron.timezone`**
    (a GUC whose default is **GMT**). A schedule of `0 3 * * *` therefore means 03:00 in
    `cron.timezone`, which is usually GMT, not Cairo.
  - **Before enabling any job, read `show cron.timezone;` and record the value.** Do not assume it.
  - `cron.timezone` is **server-level**: there is no per-job timezone in `cron.schedule()`. Every job
    on that server is read in the same zone.
  - So if the goal is 03:00 Cairo all year, either confirm that the approved scheduler supports
    `Africa/Cairo` (and set the server zone to it, which moves every other job too), or use an
    **external scheduler that supports a named zone** for this job. Converting by hand to `0 1 * * *`
    only holds while the offset holds, and Egypt's offset has changed more than once (DST was
    reintroduced in 2023), so a hand-converted cron line is a trap unless someone owns re-checking it.
  - The safe default: leave the schedule in a fixed zone and let the function compute the cutoff from
    `now()`, which is what it already does; the exact hour then matters much less than the run
    happening at all.
- **How.** Whichever scheduler the deployment already runs:
  - pg_cron, once it is verified on the target. **Read the cron line with the zone in front of it:**
    under the default `cron.timezone = GMT`, `select cron.schedule('audit-retention', '0 3 * * *',
    $$select public.purge_old_audit_records()$$);` runs at **03:00 GMT, which is 05:00 in Cairo, not
    03:00 Cairo**. If the job has to land at 03:00 Cairo, do not hand-convert the cron line and leave
    it: either put the server's `cron.timezone` on `Africa/Cairo` (which moves every other job on
    that server too) or use an external scheduler that takes a named zone. pg_cron runs as the
    database user its job is configured with, so that user has to be the owner or hold
    `nazra_retention`.
  - or an external job: `psql -X -c 'select public.purge_old_audit_records()'` connecting as that
    login role, scheduled by whatever that system uses — including a named zone if it has one.
  - The hand-converted example `0 1 * * *` (GMT) equals 03:00 Cairo **only on 24 December 2026**,
    while Egypt is on UTC+2. It is wrong for the rest of the year the moment the offset moves, so it
    is written here as an illustration of the arithmetic, not as a job to install.

**Confirm the run afterwards, against the last successful run's cutoff — not against `now()`.** The
retention function deletes `created_at < now() - interval '365 days'`, so every run moves the
boundary by however much time has passed since the previous one. A check written against `now()`
therefore measures a moving line: it can pass a minute after a good run and turn non-zero hours
later without anything having gone wrong.

So record the cutoff each run (the run time, or the boundary the run used) and verify with that
recorded value.

**The measurement needs a FULL-VISIBILITY identity — a tenant claim alone is not enough.**

`audit_trail` has RLS enabled (`relrowsecurity = t`) and not forced (`relforcerowsecurity = f`), and
its read policies are: four RESTRICTIVE tenant-scoped ones plus one PERMISSIVE policy that also
requires `has_role(auth.uid(), 'admin')`. So a logged-in member sees rows only if it is an admin of
that tenant, and a non-admin sees zero (that is exactly what check 12 measures). An identity holding
"a tenant claim" therefore proves nothing about the whole table.

One of these three has to be true, and the deployment record has to say which:

- **the table owner** — `postgres` on this stack. RLS is enabled but not forced, so the owner bypasses
  it (measured on the restore). This is the simplest full-visibility identity.
- **a role with `BYPASSRLS`** — measured on the restore: `postgres`, `service_role`, `supabase_admin`.
  Using one of these is a decision to document, because it is a privileged identity.
- **a per-tenant admin identity**, run once per tenant. It covers one tenant at a time and only
  because `tenant_audit_read` admits admins; it is not a whole-table measurement unless repeated for
  every tenant, and that has to be written down if it is the route chosen.

Never `nazra_retention`: it holds no `SELECT` on `audit_trail` at all, so a count taken as that role
is a misleading zero. Do not widen it to make the measurement possible — that would turn the
retention role into a read path for the audit log, which is exactly what it must not be.

Read both numbers so the zero is interpretable:

```sql
-- at run time, log it:  select now();      -- call this T_last
-- afterwards, as an identity that can see the table:
select count(*)                                            as visible_rows,
       count(*) filter (where created_at < (T_last - interval '365 days')) as older_than_cutoff
  from public.audit_trail;
```

`older_than_cutoff` must be 0. If `visible_rows` is 0 while the table is known to hold rows, the
zero is **not evidence** — the identity cannot see the scope (RLS or a missing `SELECT`), and the
check has to be re-run as the owner. A non-zero count on two consecutive runs means the schedule is not running or
is running as the wrong role. A gap between runs (a missed night, a paused scheduler) moves the
window by the length of the gap; the oldest rows are still deleted by the next successful run, but
the boundary is not fixed unless the function is changed to take an explicit cutoff, which is a
follow-up, not part of this package.

## Order of application

The order does not matter. The only shared object is the role `nazra_retention`, both packages
create it idempotently with the same attributes, and neither package depends on the other: this
migration and its verify script read and write `public.activity_logs` nowhere (check 13 builds its
own isolated tenant), and they touch no object of the other package. This says the two packages are
independent, not that the reverse order has been run: only the forward order has been exercised, on
the local restore.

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
owner, because checks 6, 7, 8b, 17 and 19 create temporary roles (`verify_svc`, `verify_authn`,
`verify_ret`, `verify_intruder`, `verify_intruder2`) and use `SET SESSION AUTHORIZATION` to reproduce
sessions that are not the owner. Those roles vanish with the rollback.

**Check 19 renames the shared role, and that is cluster-level.** `ALTER ROLE nazra_retention RENAME
TO nazra_retention_verify_tmp` is a catalogue change that every database on the cluster sees while the
transaction is open, not something local to the database being tested. It is renamed back inside the
same transaction and the transaction is rolled back, but the window exists. **Run the verify script
only against an isolated test cluster — never against a shared one that has other work on it.**

It prints one PASS/FAIL line per check, **keeps going after a failure**, and reports the whole
picture at the end: a summary line with the number of failures, then one exception listing every
failure it recorded. It logs counts, never row identifiers.

## Rolling back

```sh
psql -X -v ON_ERROR_STOP=1 -f ops/rollback/20261224180000_audit_trail_append_only_and_redaction_rollback.sql
```

Drops the triggers and functions, restores the 180-day retention body and the client DELETE policy on
`tenants`. It does **not** touch `nazra_retention`: the role is a cluster-level object shared with the
activity_logs package, and dropping it here would break the other package's retention. Remove it by hand,
as a decision, once nothing depends on it. It does not restore write privileges on `audit_trail`, and it
does not un-redact historical rows — masked values are gone.

## Not covered by this package

- The application test suite: not run (no checkout of the repository here).
- `TRUNCATE public.tenants CASCADE`: not run.
- `pg_cron` scheduling: not verified.
- `activity_logs`: untouched, separate package. Check 13 no longer reads or writes `activity_logs` at
  all (it builds its own isolated tenant), so the order of the two packages does not affect these
  checks; apply this one first anyway.

## Known defects recorded, not fixed here

- `public.toggle_tenant_status()` cannot run as published: it calls `is_platform_admin()` with no
  argument while the deployed signature is `is_platform_admin(_user_id uuid)`, and it flips
  `tenants.is_active`, which no policy and no `get_current_tenant()` reads.
- Table ownership is the weak point described above; a `NOLOGIN` owner role is the follow-up.
