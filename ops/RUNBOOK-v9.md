# RUNBOOK v9 — audit_trail retention door

## What this package changes

v8 let the retention function open the append-only guard by setting the GUC
`nazra.audit_retention`. Any role can set a GUC, so the guard could only tell a
member of `nazra_retention` from a non-member, not the retention function from
anyone else. Measured on a local restore of the 2026-12-25 snapshot: a role that
is a member of `nazra_retention` and holds DELETE on the table deleted all 361
rows by setting that GUC itself.

v9 keeps v8's identity lock and adds a second one that a caller cannot forge:
the purge function writes one row for its own transaction id into
`private.audit_retention_grant` (no role but the owner can read or write it) and
removes it before returning. A DELETE is allowed only when both locks are open,
so the only DELETE that ever passes is the retention function's own, and only
when a member of `nazra_retention` called it.

## Order of application

1. `20261224180000_audit_trail_append_only_and_redaction.sql` (v8) — already applied.
2. `20261225090000_audit_retention_grant_hardening.sql` (this package).

Apply in that order. v9 does not touch the v8 objects other than replacing the
guard and the retention function bodies.

## Apply

Run the file. It ends with a self-check block that raises on a half-applied or
mis-owned state, so a silent failure is not possible:

- the guard is SECURITY DEFINER and reads the grant table,
- the guard no longer calls `current_setting` (the settable GUC is gone),
- the grant table has no grantee other than its owner,
- the purge function writes the grant table,
- the four package triggers are still present,
- the guard is owned by the table owner.

Expected final notice: `CHECK OK: grant table locked, guard reads it, 4 triggers present`.

## Read-only check after apply

```sql
select p.prosecdef,
       pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner) as guard_owned_by_table_owner,
       p.prosrc like '%audit_retention_grant%' as guard_reads_grant,
       p.prosrc like '%current_setting%'    as guard_still_reads_guc
  from pg_proc p, pg_class c
 where p.oid = 'public.audit_trail_append_only()'::regprocedure
   and c.oid = 'public.audit_trail'::regclass;

select c.relacl from pg_class c where c.oid = 'private.audit_retention_grant'::regclass;
```

`guard_still_reads_guc` must be `false`. The grant table's `relacl` must list no
grantee other than `postgres`.

## Behavioural acceptance (run on a restore, never on production)

Run each case inside a transaction and roll it back. Expected SQLSTATE in
brackets; `P0001` is the append-only refusal, `42501` is a plain privilege
refusal, and the two must stay distinguishable.

| Case | Expected |
|---|---|
| UPDATE as owner | P0001 |
| DELETE as owner | P0001 |
| TRUNCATE as owner | P0001 |
| UPDATE/DELETE as `authenticated` | 42501 (table privilege) |
| UPDATE/DELETE/TRUNCATE as `service_role` | P0001 |
| `service_role` sets `nazra.audit_retention` then DELETE | P0001 |
| member of `nazra_retention` with DELETE, sets the GUC, then DELETE | P0001 |
| member of `nazra_retention` with DELETE, no GUC | P0001 |
| member calls `purge_old_audit_records()` | succeeds, deletes only rows older than 365 days |
| member calls purge, then its own DELETE in the same transaction | P0001 |
| non-member with EXECUTE calls purge | P0001 |
| `authenticated` calls purge | 42501 |
| client reads or writes `private.audit_retention_grant` | 42501 |
| `TRUNCATE tenants CASCADE` | P0001 |
| INSERT with a sensitive key | value redacted on write |

## Rollback

`ops/rollback/20261225090000_audit_retention_grant_hardening_rollback.sql`
restores the v8 guard and the v8 retention function verbatim and drops the grant
table. It brings the v8 hole back with it; use it only to undo v9, not to live.

## What v9 does not close

- The table owner can still disable or drop a trigger. A trigger cannot stop its
  own owner. This is unchanged from v8 and is why retention runs under a role
  that is not the owner.
- `session_replication_role = replica` skips triggers. Only a superuser can set
  it; a client role gets 42501. Unchanged from v8.
- A role that is a member of `nazra_retention` keeps the retention window
  (365 days) as its only deletion power, and only through the function.
