# activity_logs package — notes the reviewer needs

Package: `20261224190000_activity_logs_append_only_and_retention`
Branch: `activity-logs-append-only-review`, from `main` at `c937f3ee`.
Nothing here was measured against the published database; every number comes from a throwaway
PostgreSQL 17.12 cluster restored from the 24 Dec 2026 03:37 EET export
(archive sha256 `f4ccd6d7184314a7916201960ab4ffc73182ff715850e905ecfda91daa795f53`).

## 0. Two numbers in the earlier reports were wrong

- **22 triggers that call `log_activity()`, not 13.** Measured on the restore, and all 22 are
  exercised by verify check 9 (19 tables get a no-op UPDATE, the 3 empty ones get the smallest legal
  row inserted). The check now requires 22 of 22 and names any table that fails, with its SQLSTATE.
- **6 policies on `activity_logs`, not 4.** Four restrictive (`..._restrict_insert`, `_select`,
  `_update`, `_delete`) and two permissive (`tenant_activity_insert`, `tenant_activity_read`).

## 1. Retention: 365 days here, 180 in the audit_trail package (open mismatch)

This package keeps 365 days (owner's decision, 24 Dec 2026) in both retention functions and in every
check that calls them. The audit_trail package on its own branch still keeps 180. The two windows
should match; this package does not touch `audit_trail`, so until that package is updated the two
tables have different retention.

What the window means for segregation of duties, measured: `public.check_sod_violation()` matches a
prior conflicting action by the same user on the same entity (`entity_id` + `entity_type` + `action`)
and its body has no `created_at` predicate. It has no lookback of its own, so the retention window is
its detection window. At 365 days a conflicting pair more than a year apart is invisible. The current
table spans 11 days, so nothing in today's data is near either cutoff.

## 2. Who may purge: a named role, and the predicate every path shares

`nazra_retention` is a `NOLOGIN` role with **no privilege on the table itself** and `EXECUTE` on the
three retention functions only. `public.activity_logs_retention_allowed()` is the single predicate:
a session authenticated as the table owner, or as a member of `nazra_retention`, may purge; nobody
else. The guard, both retention paths and the maintenance wrapper all call that one function, so they
cannot drift apart.

`service_role` is deliberately **not** on the retention path: `EXECUTE` is revoked from it, and the
self-check refuses to land if it ever holds it. A PostgREST session is not a retention session.

The maintenance procedure `run_activity_logs_retention(tenant, days, batch)` runs both paths in one
call and then proves the guard is back: it counts the three guard triggers, refuses with `ZA003` if
one is missing or not enabled, and returns
`{"tenant_rows_deleted": …, "orphan_rows_deleted": …, "guard": "enabled"}`.

## 3. Two retention paths, each with its own scope

- `purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer)` — the tenant is
  a **required argument**. There is no function that sweeps every tenant in one call.
- `purge_orphan_activity_logs(p_retention_days integer, p_batch integer)` — `tenant_id IS NULL` only.
  Six such rows exist in the export, written before `ph1a_fill_log_tenant` was added.

**The tenant argument is scope, not authorization.** It says whose history is being trimmed; it does
not decide whether the caller may trim anything. Authorization is the session identity in section 2,
and it is the same predicate on both paths. Verify check 11 shows the NULL-tenant refusal is a scope
error (`22023`), separate from the identity refusal (`ZA002`).

Deletes run in batches of `p_batch` (100..50000, default 5000) so a large table is trimmed in
statements of bounded size. Honest caveat: the batches share one transaction, so locks are held until
the caller commits; a very large trim should be run as repeated calls, each its own transaction.

## 4. Redaction is in this package

`activity_logs` stores whole-row copies in `old_values` / `new_values`. A `BEFORE INSERT` trigger
(`activity_logs_redact` → `activity_logs_redact_row(jsonb)`) masks by column name, not by table:

- identifying — `national_id`, `bank_account`, `iban`, `account_number`, `card_number` → `****` plus
  the last four characters (`****` when the value is four characters or shorter, null when it is not
  a string);
- secrets → nulled. The audit_trail package's list plus the reviewer's extended one: `password`,
  `password_hash`, `encrypted_password`, `password_salt`, `salt`, `secret_key`, `secret_encrypted`,
  `api_key`, `access_token`, `refresh_token`, `two_factor_secret`, `totp_secret`, `mfa_secret`,
  `otp_secret`, `backup_codes`, `recovery_codes`, `confirmation_token`, `token_hash`,
  `link_token_hash`, `refresh_token_hmac_key`, `client_secret`, `client_secret_hash`, `hmac_key`,
  `jwt_secret`, `service_role_key`, `anon_key`, `session_token`, `private_key`.

The key stays in the jsonb after redaction: a reader still sees that the column was part of the
change, he just cannot see the value. Top-level keys only, the same scope the audit_trail package
uses. `credit_limit` and `base_salary` are deliberately not masked (the partner's decision on the
audit_trail package).

Measured on the export: 13 rows carry an identifying key and all 32 of those occurrences are JSON
null — the test data has the columns but no values in them. The backfill therefore reports 0 here; it
exists for a database that does carry them, and it is idempotent.

Why this package carries redaction: the first audit_trail branch created an `activity_logs_redact`
trigger, and branches v2, v3 and v4 removed it and list `public.activity_logs` as out of scope.

## 5. The gate reads `session_user`, and the refusal has its own SQLSTATE

The first draft gated the delete path on `current_user` = table owner plus
`has_function_privilege(current_user, …)`. Inside a `SECURITY DEFINER` function — which is exactly
where the retention functions run — `current_user` is the *function owner*, so both conditions were
true for every caller that could reach the definer: decoration, with the `EXECUTE` revoke as the only
real barrier. Corrected: the predicate tests `session_user`, which stays the role that connected.

The guard answers with `ZA001`, the retention functions with `ZA002`, the maintenance procedure with
`ZA003`. The database's own privilege and RLS refusals stay `42501`, so a caller can tell "the log is
append-only" from "you have no privilege" without reading the message.

## 6. The SECURITY DEFINER assumption, stated and measured

`public` holds 191 `SECURITY DEFINER` functions. Ten mention `activity_logs`: the four this package
adds, and seven that were already there — `log_activity`, `log_bulk_operation`,
`check_sod_violation`, `admin_set_user_active`, `guard_invoice_self_approval`,
`save_role_section_permissions`, `save_user_permissions`. None of the seven updates, deletes or
truncates the table; they insert or select. That is a check against `pg_proc.prosrc`, not an
assumption, and verify check 19 re-runs it on whatever database the script is pointed at.

If one of them ever did, the guard refuses it: inside a definer function `session_user` is still the
caller, so a client-called definer cannot delete, and an owner-called one also needs the flag.

Every `SECURITY DEFINER` function in this package sets `search_path = pg_catalog, public`, and the
self-check refuses to land if one does not.

## 7. The client INSERT path stays, and it has a dated follow-up

`src/pages/admin/UserPermissionsPage.tsx` (lines ~338–346) writes `action: 'user.lock' / 'user.unlock'`
straight from the client with its own `user_id`. So `INSERT` stays with `authenticated`; the package
only tightens the policy. The published policy allowed `user_id IS NULL`; it now requires
`user_id = auth.uid()`, so a client row is written under the name of whoever wrote it. Verify checks
8, 8b and 8c cover the three cases (own id allowed, someone else's refused, no author refused).

**Dated follow-up (owner's decision): by 15 Jan 2027** that write moves to a scoped RPC and `INSERT`
is taken away from `authenticated`. The date sits before the first real run (1 Feb 2027) and after
the current work settles, so this stays a scheduled change rather than an open-ended one.

What the identity pin does and does not buy: `user_id = auth.uid()` makes a client row say who wrote
it. It does **not** make the rest of the row honest — `action`, `entity_id`, `old_values` and
`new_values` are still whatever the client sent — and `check_sod_violation()` reads this log to decide
whether a user did a conflicting action earlier. The RPC, which can validate the whole row, is the
real fix; this is a temporary identity improvement.

## 8. pg_cron: unverified

There is no scheduler wired here. `pg_cron` is not installed on the local restore and no query was
made against the published database, so whether it runs there is unverified. The retention run is now
a named role plus a maintenance procedure, so a scheduler only has to call
`run_activity_logs_retention(...)` as a member of `nazra_retention`.

## 9. Known defect, deliberately not fixed here: `rollback-restore`

`supabase/functions/rollback-restore/index.ts` deletes with `service_role` from every table listed in
`snap.tables`:

    await supabaseAdmin.from(table).delete().eq("tenant_id", tenantId);

It does not filter the forbidden tables first. `restore-backup` rejects `activity_logs` up front
(`TABLE_FORBIDDEN`), so a snapshot made by that function never lists it — but a snapshot created
before that guard, or by hand, would. In that case the rollback of `activity_logs` now fails on the
append-only guard, the per-table error is recorded, and the run is marked `failed` instead of
rewriting history. Right outcome for the log, wrong shape for the function: it should skip the
forbidden tables and say so. Separate fix, separate change.

## 10. The rollback script's end state is not safe

`ops/rollback/...` restores the measured 24 Dec state, which hands `authenticated` UPDATE, DELETE and
TRUNCATE on the log again and reopens the client INSERT policy to rows with no author. It exists so
the package can be undone on a test database, not as a resting place in production. Its header says
so, and its final notice repeats it.

## 11. Open exposure recorded, not decided here

A tenant admin can read every `activity_logs` row of his tenant, including the `old_values` /
`new_values` copies, even where the source table denies him the column. Redaction narrows what is
stored; it does not narrow who can read it. That is the owner's decision, not this package's.

## 12. Not done here

- The application's own test suite was not run: there is no clone of the repository on this machine —
  access is the GitHub web session only — so app tests, lint and typecheck were not executed. What was
  run is the SQL verify script against the restored database.
- `audit_trail` itself. Separate package on its own branch; the only change this task made there is a
  separate one-file follow-up on branch `audit-append-only-redaction-review-v4`
  (`20261224195000_audit_retention_gate_session_user.sql`), because its retention gate had the same
  `current_user` problem.

## 13. Two properties worth knowing before reading the verify output

- `created_at` defaults to `now()`, which is the transaction timestamp, so every row written inside
  one transaction shares it. Check 17b looks for values, not for "the newest row".
- Foreign keys: `activity_logs_tenant_id_fkey` is `NO ACTION` (`confdeltype = 'a'`) and no table
  references `activity_logs`, so no cascade path reaches the log. Check 22 asserts both and shows the
  tenant delete is refused by the FK.
