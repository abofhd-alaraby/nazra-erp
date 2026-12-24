# activity_logs package — notes the reviewer needs

Package: `20261224190000_activity_logs_append_only_and_retention`
Branch: `activity-logs-append-only-review`, from `main` at `c937f3ee`.
Nothing here was measured against the published database; every number comes from a throwaway
PostgreSQL 17.12 cluster restored from the 24 Dec 2026 03:37 EET export
(archive sha256 `f4ccd6d7184314a7916201960ab4ffc73182ff715850e905ecfda91daa795f53`).

## 1. Retention: 365 days here, 180 in the audit_trail package (open mismatch)

This package keeps 365 days (owner's decision, 24 Dec 2026). The audit_trail package on its own
branch still keeps 180. The two windows should match; this package does not touch `audit_trail`, so
until that package is updated the two tables have different retention. Whoever lands either one
should land the pair.

What the window means for segregation of duties, measured: `public.check_sod_violation()` matches a
prior conflicting action by the same user on the same entity (`entity_id` + `entity_type` + `action`)
and its body has no `created_at` predicate. It has no lookback of its own, so the retention window is
its detection window. At 365 days a conflicting pair more than a year apart is invisible. The current
table spans 11 days (2026-12-03 to 2026-12-13, 232 rows), so nothing in today's data is near either
cutoff.

## 2. Redaction is not in this package, and the audit_trail branches disagree about it

`activity_logs` stores whole-row copies in `old_values` / `new_values`, including `national_id`,
`bank_account`, `iban`, `base_salary` and `credit_limit` from the 22 tables that call
`log_activity()`. This package locks the table without masking any of it.

- Branch `audit-append-only-redaction-review` (the first one) creates `public.activity_logs_redact()`
  and a `BEFORE INSERT` trigger `activity_logs_redact` on `public.activity_logs`, which runs
  `audit_redact_row()` over `old_values` and `new_values`.
- Branches `-v2`, `-v3` and `-v4` removed it: each says `OUT OF SCOPE, DELIBERATELY:
  public.activity_logs`.

So whether activity_logs gets redacted depends on which audit_trail package lands. The two mechanisms
do not conflict: this package only touches `UPDATE`, `DELETE` and `TRUNCATE`, and the redaction
trigger only touches `INSERT`. Verified together on the restore — check 17 in the verify script runs
only when `activity_logs_redact` exists and proves both still behave.

## 3. Known defect, deliberately not fixed here: `rollback-restore`

`supabase/functions/rollback-restore/index.ts` deletes with `service_role` from every table listed in
`snap.tables`:

    await supabaseAdmin.from(table).delete().eq("tenant_id", tenantId);

It does not filter the forbidden tables first. `restore-backup` rejects `activity_logs` up front
(`TABLE_FORBIDDEN`), so a snapshot made by that function never lists it — but a snapshot created
before that guard, or by hand, would. In that case the rollback of `activity_logs` now fails on the
append-only guard, the per-table error is recorded, and the run is marked `failed` instead of
rewriting history. That is the right outcome for the log and the wrong shape for the function: it
should skip the forbidden tables and say so. Separate fix, separate change.

## 4. pg_cron: unverified

There is no scheduler for the retention run. `pg_cron` is not installed on the local restore and no
query was made against the published database, so whether it runs there is unverified. Both retention
functions are owner-only (`EXECUTE` revoked from `public`, `anon`, `authenticated`), so until a
schedule exists the purge is a manual owner run.

## 5. The application's own test suite was not run

There is no clone of the repository on this machine — access is the GitHub web session only — so the
app tests, lint and typecheck were not executed. What was run is the SQL verify script against the
restored database. Nothing in this package claims the app's test suite passes.

## 6. Read access is admin-only in practice

Measured on the restore: a non-admin member (role `sales`) sees 0 rows in `activity_logs`, an admin
sees all 226 of the tenant's rows. That comes from `tenant_activity_read` and is unchanged by this
package, but it means a customer's activity tab is empty for anyone who is not an admin.

## 7. The retention gate: why it reads `session_user`

The first draft of this package gated the delete path on `current_user` = table owner plus
`has_function_privilege(current_user, …)`. Inside a `SECURITY DEFINER` function — which is exactly
where the retention functions run — `current_user` is the *function owner*, so both conditions were
true for every caller that could reach the definer. The gate collapsed to the transaction flag, and
the only real barrier was the `EXECUTE` revoke. Corrected here: the guard and both retention
functions test `session_user`, which stays the role that connected even inside a definer. Verified
with the shape that defeats the old test: a non-owner session, `SET ROLE` to the owner (effective
user = owner), the flag set and `EXECUTE` granted — refused by the guard, and the function refuses
on its own `session_user` check before it ever reaches the DELETE (checks 14 and 18).

Consequence worth knowing: the purge now needs a session authenticated as the table owner. A
PostgREST session (`authenticator` → `SET ROLE service_role`) is not one, so the retention run has to
come from an owner connection or a scheduler running as the owner. That is the intent, and it is why
section 4 above matters.

The same pattern exists in the audit_trail package (`current_user` + `has_function_privilege(current_user, …)`
inside its own `SECURITY DEFINER` purge). It is recorded there with the same fix.
