# activity_logs package — notes the reviewer needs

Package: `20261224190000_activity_logs_append_only_and_retention`
Branch: `activity-logs-append-only-review-v4`, from `main` at `c937f3ee`. **Five delivery files**
(the migration, the verify script, the rollback script, these notes, and the single-transaction
runner) sit on a branch whose commit count is larger because each review round added commits on top;
`compare` counts commits, not files, so the two numbers are different on purpose. The earlier
branches (`activity-logs-append-only-review`, `-v2`, `-v3`) are kept as history only. The verify
script runs **36 numbered checks** and prints **six numbered notes** (9, 9b, 10, 19, 20, and 25 only
when audit_trail is not installed); a note is neither a check nor a pass.
Nothing here was measured against the published database; every number comes from a throwaway
PostgreSQL 17.12 cluster restored from the export taken on 24 Dec 2026 at 03:37 EET, which held
232 rows in `public.activity_logs` (226 under one tenant, 6 with `tenant_id` NULL) and 632 kB in the
table.

## 0. Three things in the earlier reports were wrong

- **22 triggers that call `log_activity()`, not 13.** Measured on the restore: 22 triggers across 22
  tables. Verify check 9 does not hard-code that number — it reads every trigger that calls
  `log_activity()` from the catalog (`pg_trigger` joined to `pg_proc`) and requires **each one it
  finds** to write a row, naming any table that fails with its SQLSTATE. On this snapshot that is 22
  of 22 (19 tables get a no-op UPDATE, the 3 empty ones get the smallest legal row inserted); on an
  environment with 25 it would exercise 25, and if a trigger stops writing it says which table.
  **So "22 triggers and 6 policies" are snapshot numbers, not a guarantee for every environment.**
  They describe the export this package was measured on, and they are what the header's counts mean.
- **6 policies on `activity_logs`, not 4.** Four restrictive (`..._restrict_insert`, `_select`,
  `_update`, `_delete`) and two permissive (`tenant_activity_insert`, `tenant_activity_read`).
- **Where TRUNCATE came from.** I first attributed it to the grant loop in
  `20260609065518_*.sql`. That loop grants `select, insert, update, delete` only, so it cannot be the
  source. `TRUNCATE` on this table comes from the schema-wide `ALTER DEFAULT PRIVILEGES ... GRANT`
  statements: the privilege set is `arwdDxtm`, and `D` there is TRUNCATE.

  Measured on the restore, `pg_default_acl` for schema `public`, relation type, has exactly two rows —
  and **which row applies is decided by the role that creates the table**, not by the table:

      creating role supabase_admin: {postgres=arwdDxtm, anon=arwdDxtm, authenticated=arwdDxtm, service_role=arwdDxtm}
      creating role postgres:       {postgres=arwdDxtm, authenticated=arwdDxtm, service_role=arwdDxtm}

  A table created by `supabase_admin` hands `anon` TRUNCATE too; one created by `postgres` does not.
  `activity_logs` is owned by `postgres`, and its ACL in the measured 24 Dec state is
  `{postgres=arwdDxtm, authenticated=arwdDxtm, service_role=arwdDxtm}` — the second row, character
  for character, including the `D`. That is also why `anon` holds nothing on this table: the
  `postgres`-grantor default omits it, while a table created by `supabase_admin` would hand it
  `arwdDxtm` too.

  Live proof that the default is the source, run on the restore: create a table in `public` as
  `postgres` with no grant of any kind, and it is born with the same ACL —

      create table public.zz_acl_probe(id int);
      select relacl from pg_class where oid='public.zz_acl_probe'::regclass;
        {postgres=arwdDxtm/postgres,authenticated=arwdDxtm/postgres,service_role=arwdDxtm/postgres}
      select has_table_privilege('authenticated','public.zz_acl_probe','TRUNCATE');  -- t
      select has_table_privilege('anon','public.zz_acl_probe','TRUNCATE');           -- f

  So a new table in `public` is born with TRUNCATE for every client role that the default names,
  which is why this package revokes it explicitly instead of assuming a grant loop covers it. The
  probe table was dropped straight away and the package re-applied; nothing was kept.

## 1. Retention: 365 days, the same as the audit_trail package

This package keeps 365 days (owner's decision, 24 Dec 2026) in both retention functions and in every
check that calls them. The audit_trail package was moved to 365 days as well, so the two tables keep
the same window; this package does not touch `audit_trail` itself.

What the window means for segregation of duties, measured: `public.check_sod_violation()` matches a
prior conflicting action by the same user on the same entity (`entity_id` + `entity_type` + `action`)
and its body has no `created_at` predicate. It has no lookback of its own, so the retention window is
its detection window. At 365 days a conflicting pair more than a year apart is invisible. The current
table spans 11 days, so nothing in today's data is near either cutoff.

## 2. Who may purge: a named role, and the predicate every path shares

`nazra_retention` is a `NOLOGIN` role with **no privilege on the table itself** and `EXECUTE` on the
three retention functions only.

**The scheduling role is not created by this package.** A scheduler cannot connect as
`nazra_retention` itself (no login), so something has to hold a login role that is a member of it.
That is a **later design decision**, and this package creates no permanent login role. What verify
check 20 does is create `nazra_retention_scheduler` **inside its own transaction**, grant it
`nazra_retention`, run `run_activity_logs_retention(...)` from a session authorized as it, prove the
old row went and the three guard triggers are still enabled, and then roll the whole thing back with
everything else. It proves the membership path works; it leaves no role behind.

**What privilege the migration itself needs on the role.** `nazra_retention` is created when absent
and normalised to `NOLOGIN NOINHERIT` when present. Creating or altering a role needs `SUPERUSER` or
`CREATEROLE`; the migration runs as the table owner, which on the snapshot is `postgres` and has it.
If the deployment runs the migration as a lesser role, the role block fails and the transaction
aborts — loudly, not silently. **The restore does not prove the live database's privilege model**:
whether the role already exists there, and which role applies the migration, are facts about the
live system that were never read (no query was made against it). `public.activity_logs_retention_allowed()` is the single predicate:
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
  the last four characters, and `****` alone when the value is **shorter than 8 characters**, so a
  5-to-7 character value reveals no character at all (null when the value is not a string). The
  threshold matches the audit_trail package, which masks below 8 as well: the two packages now agree
  on the stricter rule. **Before:** this package kept the last four characters for any value longer
  than 4, so a 5-, 6- or 7-character value leaked four of its characters. **After:** nothing is kept
  below 8. Verify check 17a writes a 6-character value and asserts it comes out as `****`, and the
  migration's self-check asserts 5, 7 and 8 characters (the last one keeps `****5678`);
- secrets → nulled. The audit_trail package's list plus the reviewer's extended one: `password`,
  `password_hash`, `encrypted_password`, `password_salt`, `salt`, `secret_key`, `secret_encrypted`,
  `api_key`, `access_token`, `refresh_token`, `two_factor_secret`, `totp_secret`, `mfa_secret`,
  `otp_secret`, `backup_codes`, `recovery_codes`, `confirmation_token`, `token_hash`,
  `link_token_hash`, `refresh_token_hmac_key`, `client_secret`, `client_secret_hash`, `hmac_key`,
  `jwt_secret`, `service_role_key`, `anon_key`, `session_token`, `private_key`.

**One source for the key lists.** The first draft had the trigger's copy of the lists and a separate
literal list inside the backfill filter, and the backfill looked for five identifying keys only — so a
historical row whose only sensitive key was a secret would never have been selected. Corrected:
`public.activity_logs_identifying_keys()` (5 keys) and `public.activity_logs_secret_keys()` (28 keys)
are the only definitions; `activity_logs_sensitive_keys()` is their union (33), and both the trigger
and the backfill read them. The self-check asserts the three counts, that the union is exactly the two
lists concatenated, that no key repeats, and that `activity_logs_redact_row` reads the functions
instead of carrying a literal list. Verify check 17d proves the other half on data: it writes a row
whose only sensitive key is `secret_encrypted` with the trigger off (so the row looks pre-migration),
runs the backfill, and asserts the value became `null` and the key is still present.

The backfill is now `public.backfill_activity_logs_redaction()` rather than an anonymous `DO` block:
`SECURITY DEFINER`, gated on `session_user` = table owner (`ZA002`), `EXECUTE` revoked from every
client role, lifting the guard for its own UPDATE and re-enabling it before it returns. An anonymous
block could not be gated, could not be re-run by an operator, and could not be checked.

**Who may call the redaction machinery.** Nothing on the client side. The two key functions, the
union function, `activity_logs_redact_row(jsonb)` and both trigger functions have `EXECUTE` revoked
from `PUBLIC` and from `anon`, `authenticated` and `service_role` — `PUBLIC` is the grant that
mattered, because it is the default and a named-role revoke alone leaves it in place. The redaction
trigger (`activity_logs_redact`) runs `SECURITY DEFINER`, so it reaches the helpers as its owner and
a client INSERT still gets redacted (checks 8 and 17), while a client calling
`activity_logs_redact_row()` directly is refused with `42501` (check 23). The audit_trail package
does the same thing with its own two key functions.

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

The guard trigger runs `SECURITY DEFINER`, because the internal predicate is no longer executable by
clients and a caller without `EXECUTE` would otherwise get `42501` instead of the guard's own answer.
That is safe for exactly one reason, and it is the same reason the gate was written this way:
`SECURITY DEFINER` changes `current_user`, never `session_user`, and the decision is on
`session_user`. The self-check refuses to land if the guard is not `SECURITY DEFINER`, or if the
predicate stops reading `session_user` or stops tolerating a missing role.

**A standing constraint that comes with that:** the guard's body reads and writes **no application
data**. It reads the transaction flag, asks the authorization predicate, counts two catalog rows
(`pg_proc` joined to `pg_class`) and either returns the old row or raises. Nothing in it selects from
or writes to another table. That is what keeps "runs as the owner" from meaning anything more than
"can call the internal predicate". Any future change that reads or writes application data inside
this function executes with the owner's privileges, bypassing whatever the caller's role could do,
and it needs a fresh review before it lands — not an edit made in passing.

The first draft gated the delete path on `current_user` = table owner plus
`has_function_privilege(current_user, …)`. Inside a `SECURITY DEFINER` function — which is exactly
where the retention functions run — `current_user` is the *function owner*, so both conditions were
true for every caller that could reach the definer: decoration, with the `EXECUTE` revoke as the only
real barrier. Corrected: the predicate tests `session_user`, which stays the role that connected.

The guard answers with `ZA001`, the retention functions with `ZA002`, the maintenance procedure with
`ZA003`. The database's own privilege and RLS refusals stay `42501`, so a caller can tell "the log is
append-only" from "you have no privilege" without reading the message.

## 6. The SECURITY DEFINER assumption, stated and measured

`public` holds 191 `SECURITY DEFINER` functions. **Thirteen** of them mention `activity_logs` in their
source: **six** from this package (`activity_logs_append_only`, `activity_logs_redact`,
`backfill_activity_logs_redaction`, `purge_old_activity_logs`, `purge_orphan_activity_logs`,
`run_activity_logs_retention`) and **seven** that were already there — `log_activity`,
`log_bulk_operation`, `check_sod_violation`, `admin_set_user_active`,
`guard_invoice_self_approval`, `save_role_section_permissions`, `save_user_permissions`. Six plus
seven is thirteen; an earlier draft said "ten, four of them ours", which was wrong on both numbers.
None of the seven pre-existing ones updates, deletes or truncates the table; they insert or select.
That is a check against `pg_proc.prosrc`, not an assumption, and verify check 19 re-runs it on
whatever database the script is pointed at.

**The migration file's own header still carries the older wording** ("Ten mention activity_logs: the
four this package adds ... and seven that were already there"). It is left exactly as it is on
purpose: the migration's sha256 `c427aed9...` is the fingerprint this package is delivered with, and
editing a comment inside it would change that fingerprint. The corrected count is the one in this
section — thirteen, six of them this package's — and this note is where the correction lives.

**Check 19 is a textual screen, not a proof of coverage.** The regex reads function source, so it
cannot see a statement built at run time (`execute format(...)`) and it cannot see the table reached
through a view. It is there to catch an obvious mutation added later, and its header says so. The
actual guarantee is the guard: any UPDATE, DELETE or TRUNCATE by any caller is refused unless the
session is the table owner or the retention role, whatever function wraps it (checks 4–7, 14, 18).
The package's own write paths — the three retention functions and the redaction backfill — are
excluded from check 19 by name, each with its own gate.

If one of them ever did, the guard refuses it: inside a definer function `session_user` is still the
caller, so a client-called definer cannot delete, and an owner-called one also needs the flag.

Every `SECURITY DEFINER` function in this package sets `search_path = pg_catalog, public`, and the
self-check refuses to land if one does not.

## 7. The client INSERT path stays, and it has a dated follow-up

`src/pages/admin/UserPermissionsPage.tsx` (lines ~338–346) writes `action: 'user.lock' / 'user.unlock'`
straight from the client with its own `user_id`. So `INSERT` stays with `authenticated`; the package
only tightens the policy. The published policy's WITH CHECK allowed `user_id IS NULL`; it now requires
`user_id = auth.uid()`, so a client row is written under the name of whoever wrote it. Verify checks
8, 8b and 8c cover the three cases (own id allowed, someone else's refused, no author refused).

**One honest qualification on the no-author case:** in the snapshot schema `activity_logs.user_id` is
`NOT NULL`, so a row with no author could never have landed even under the old policy — the policy
allowed it, the column did not. Check 8c still exercises it, and what it observes is the policy
refusing with `42501` before the NOT NULL constraint is reached. So it documents the tightening and
guards a future schema where the column becomes nullable; it is not evidence of a hole that existed.

**What that screen actually does when the insert is refused** (read from the source at `c937f3ee`,
lines 332–358, not from a run — the app test suite was not run, see section 12):

    const { error } = await supabase.from('profiles').update({ is_active: active }).eq('id', userId);
    if (error) throw error;
    const { data: tenantData } = await supabase.rpc('get_current_tenant');
    const { data: auth } = await supabase.auth.getUser();
    await supabase.from('activity_logs').insert({ ..., user_id: (auth?.user?.id ?? null) as unknown as string });
    ...
    onSuccess: () => { ...; toast.success('تم تحديث حالة الحساب'); },
    onError: (error) => { logErrorSafely(...); toast.error(getSafeErrorMessage(error)); },

The insert's result is awaited and **discarded** — its `error` is never read. So on the empty-`user_id`
path (session expired, `getUser()` errored) the new policy refuses the row with `42501`, supabase-js
returns `{error}` instead of throwing, the mutation still resolves, `onSuccess` fires, and the admin
sees **"تم تحديث حالة الحساب"** — the success toast — while the account really was locked or unlocked
and **no audit row exists**. The refusal is invisible: no toast, no console error from this path, and
the profile update has already committed, so there is nothing to retry.

**This is a product defect, recorded as one on 24 Dec 2026, not a gap in the log.** The screen
reports success for an action it did not audit: the account really was locked or unlocked, the person
who did it saw "تم تحديث حالة الحساب", and no audit row exists and no message says so. The log's whole
purpose is to make that action attributable, and here it silently is not. It follows that the follow-up
below is a **defect fix**, not an improvement: until the scoped RPC lands, every lock/unlock performed
without a readable session is silently unlogged. The honest statement today is exactly that. Two smaller notes on the same path: the insert is not
transactional with the `profiles` update (PostgREST, two statements), and `tenant_id` comes from
`get_current_tenant()` — if that RPC returns null the policy's tenant clause refuses the row the same
silent way.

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

**What a manual reversal does not undo:** it restores grants, policies, triggers and functions. It
does **not** bring back rows the retention path deleted, and it does **not** un-redact values the
redaction already masked or nulled — those values are gone from the table. Both facts follow from
what the package does, not from a test: the redaction runs before the row is stored, and the purge
deletes rows outright.

**It is not a recovery path.** The change is applied by the single-transaction runner
(`ops/run/20261224190000_runner.sql`), so a failure anywhere inside it aborts the whole file and the
database is left exactly as it was — there is nothing to recover and the rollback script is not run.
If the migration lands and something is later found wrong, the answer is a forward fix, not this
script. The script is a **reversal tool for a test database**, run deliberately, by hand, with the
understanding that its end state is less safe than the state it removes.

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
- Two privileges of the account that would run this file on the published database: its ownership of
  `public.activity_logs`, and its right to create or alter the shared role `nazra_retention`. Neither
  was read there, because nothing here touched the published database. What happens when either is
  missing is in section 18: the first statement that needs it raises, the client stops, no verdict row
  is printed, and nothing permanent changes.

## 13. Three properties worth knowing before reading the verify output

- `created_at` defaults to `now()`, which is the transaction timestamp, so every row written inside
  one transaction shares it. Check 17b looks for values, not for "the newest row".
- Foreign keys: `activity_logs_tenant_id_fkey` is `NO ACTION` (`confdeltype = 'a'`, consistent with
  the repo migration `20260204082321` line 59, which writes `REFERENCES` with no `ON DELETE`), and no
  table references `activity_logs`. So `DELETE FROM tenants` is refused by the foreign key before the
  guard is even consulted, and deleting a company is blocked by log rows as long as they exist.
  Check 22 asserts all of that.
- `TRUNCATE` is a separate path and must be written as one: `TRUNCATE tenants CASCADE` does not go
  through the foreign key's `NO ACTION` (TRUNCATE does not run row-level referential actions) — it
  truncates the referencing table. That is exactly why the guard covers TRUNCATE, and why removing the
  grant alone would not have been enough. Check 3c proves it: as the table owner,
  `TRUNCATE public.tenants CASCADE` is refused by the guard with `ZA001`.
- **A schema difference stops the migration instead of half-applying it.** The self-check at the end
  of the migration asserts the objects it just created, the role's attributes, the grants and the
  trigger set; on a database whose schema differs (a renamed column, an existing policy with another
  name, a role that cannot be altered) it raises and the runner's transaction rolls back. That is the
  intended behaviour, and it means a failed run on an unfamiliar database is a schema question to
  answer, not a partial install to patch by hand.
- The retention flag (`nazra.activity_retention`) is transaction-local, and both purge functions
  clear it on the failure path before re-raising, so a raise inside the delete loop cannot leave it
  `'on'` for the rest of the transaction. Verify check 24 attaches a trigger that raises on the first
  row, runs the purge, catches the error and asserts the setting is back to `off`.
- Two layers, both kept, neither a substitute for the other. Layer one is grants and policies: UPDATE,
  DELETE and TRUNCATE off `authenticated`/`anon`, the INSERT policy pinned to `user_id = auth.uid()`,
  restrictive policies on UPDATE and DELETE. Layer two is the trigger guard, which refuses
  UPDATE/DELETE/TRUNCATE regardless of who holds a grant or what a future policy says. RLS is not a
  substitute for either: the table owner and `service_role` bypass RLS, and a policy change can widen
  what a client may attempt. Removing the grant is what stops the statement early; the guard is what
  makes the property hold if the grant comes back.

## 14. Order of execution: no dependency either way

Either package can land first. Nothing in this file reads anything `audit_trail` creates, nothing in
that package reads anything here, and the one shared object — the cluster-level role
`nazra_retention` — is created idempotently by both (section 17). The proof is mechanical: this
package's migration and verify reference no `audit_` object, and the role creation is
`if to_regrole('nazra_retention') is null then create ... else alter ... end if`.

The earlier version of this section said `audit_trail` had to land first, because its verify script
deleted rows from `activity_logs` inside its transaction and this guard would refuse that delete.
**audit_trail v8 no longer touches `activity_logs`**, so that constraint is gone and the claim is
withdrawn. The only surviving reason to order anything is if a future audit_trail version writes to
`activity_logs` again: then it must land first, because once this file is applied that write is
refused with `ZA001`.

## 15. The guard closes DELETE if either retention function is missing, on purpose

`activity_logs_append_only()` allows a delete only when the session is the table owner or a member of
`nazra_retention` **and** the transaction flag is on **and** the retention predicate says yes. If
`purge_old_activity_logs` or `purge_orphan_activity_logs` were dropped while the guard stayed, the
guard's own call to the predicate would fail and every DELETE — including the owner's — would be
refused. That is deliberate: the failure mode is "nobody can delete", not "everybody can". The
rollback script drops the guard and the retention functions together, in that order, so the
half-state cannot be produced by the package's own scripts. If someone drops a retention function by
hand, the fix is to re-run this migration (it is idempotent) or to drop the guard trigger explicitly.

## 16. Old signatures are dropped by name, and absence is checked by full signature

`DROP FUNCTION` in this package names the old signatures explicitly:
`purge_old_activity_logs(uuid, integer)` and `purge_orphan_activity_logs(integer)`. Creating a
three-argument function does not replace a two-argument one; it sits beside it, and the old one would
still be callable with its old default retention and no batch bound. Absence is checked by schema plus
full signature (`pg_proc` join `pg_namespace`, comparing against
`to_regprocedure`-style identity), not by name alone, in the migration self-check, in verify check
19b, and in the rollback script — where the check covers every package function, any signature.

## 17. The retention role is cluster-level and shared

`nazra_retention` is not this package's object. It lives on the cluster, and both this package and
the audit_trail package create it. Four rules follow, and the package implements all four:

1. **Creation is idempotent and the attributes are agreed.** The migration creates it only when
   `to_regrole('nazra_retention')` is null, and otherwise normalises it with
   `ALTER ROLE ... NOLOGIN NOINHERIT`. The pair is `NOLOGIN` + `NOINHERIT` in both packages, so the
   two cannot drift. The role holds no privilege on `activity_logs` and `EXECUTE` on the three
   retention functions only.
2. **The rollback does not drop it.** Dropping a shared role from one package's rollback would break
   the other package's retention the moment it is still in place: its functions lose `EXECUTE` and
   its membership check starts failing. The rollback prints a notice saying the role is left in
   place, and its header says why. Removing the role is a manual, cluster-level decision, taken only
   after confirming that no package or scheduled job depends on it.
3. **A missing role is a refusal, not an error.** The predicate reads it with
   `to_regrole('nazra_retention')` and answers `false` when it is absent; `pg_has_role()` on a
   missing role would raise `42704` and turn "you may not purge" into a crash. The owner path is
   decided **before** the role is looked at, so a missing role cannot lock the owner out of
   retention, and nothing depends on the order of the guard's conditions to protect that path. The
   retention functions raise `ZA002` with a hint that names the real cause ("the shared role ...
   does not exist in this cluster").
4. **It is measured, not assumed.** Verify check 20a reads `rolcanlogin` and `rolinherit` from
   `pg_roles`; check 20b puts the member under `SET ROLE` and asks `has_table_privilege` for INSERT,
   UPDATE, DELETE and TRUNCATE, so membership is not mistaken for the whole answer; check 20c renames
   the role away inside the transaction and proves the refusal path: `false` for a client, `true` for
   the owner session, and `ZA002` with the missing-role hint for an outsider that holds `EXECUTE`.

### The runbook, in words

- **What exists after this package:** the `NOLOGIN NOINHERIT` role `nazra_retention`, with `EXECUTE`
  on the three retention functions and nothing else. **No login role is created.** Verify check 20
  creates a temporary member (`nazra_retention_scheduler`) inside its transaction, proves the
  membership path can run `public.run_activity_logs_retention(tenant, days)`, and rolls it back.
- **What a later design has to add:** one login role, member of `nazra_retention`, used by whatever
  runs retention. Creating it is a separate, deliberate step with its own review; this package does
  not create it and the verify does not leave it behind.
- **What does not exist:** a wired schedule. `pg_cron` is not installed on the local restore and was
  not queried on the published database, so whether it runs there is unverified (section 8). Until
  it is wired, retention is a **manual, documented step**: connect as a member of `nazra_retention`
  (the login role a later design adds), run
  `select public.run_activity_logs_retention('<tenant uuid>', 365);` once per tenant, daily, outside
  business hours, and keep the returned JSON with the run's date.
- **"The member can run retention" and "a schedule is wired" are different statements.** The first is
  proven locally; the second is not. Do not read check 20 as evidence of a schedule.
- **Removing the role** is not part of any rollback. It is a cluster-level decision, recorded and
  taken deliberately, after both packages are known to be retired.

## 18. The runner: how the change is applied, and how it proves itself

`ops/run/20261224190000_runner.sql`, in this order:

    (before the transaction, session level)
      set_config('nazra.runner_nonce', <fresh uuid>, false)
      set_config('nazra.runner_pre',  '<nonce>:unset', false)
      set_config('nazra.runner_in',   '<nonce>:unset', false)
      verify all three read back as written, and in that same statement set
        nazra.runner_ready = '<nonce>:ok'
      read the state once and record it as '<nonce>:on|off'
    BEGIN;
      stage 0, inside the transaction:  not ready / already finished / no answer / an answer that is
                                        not for THIS nonce  -> RAISE (nothing is claimed);
                                        prior state "already applied" -> RAISE
      <the migration file, byte for byte>
      stage 3, inside the transaction, before COMMIT:  ONE read of the state, used for the record and
                                        for the refusal alike; records '<nonce>:ok' or
                                        '<nonce>:missing'; raises if anything is missing
    COMMIT;
    snapshot of the finished mark, in its own statement (nazra.runner_finished_before)
    the verdict row, after the transaction: reads the state and the records, requires the nonce to
    match, and prints one of
      UNKNOWN: ... / NOT APPLIED: <what is missing> / ALREADY APPLIED / APPLIED OK /
      INCOMPLETE: ... / PRESENT, NOT BY THIS RUN
      (counted at the end of this section: five state lines + six UNKNOWN lines = eleven
       messages in six families)
    then marks the attempt finished (nazra.runner_finished = <nonce>)

**Why a nonce, and why session level.** A session-level setting written inside a transaction that is
rolled back falls back to the value it held before — which may be an older attempt's. A
transaction-local setting (`SET LOCAL`) disappears at COMMIT, and the verdict row runs after COMMIT and
still has to read what the transaction recorded. So the records are session level and every one of them
carries a nonce drawn fresh for the attempt.

**Isolation of the attempt, in five parts.**

1. Both records start at the explicit value `<nonce>:unset` — not at whatever the session held.
2. The setup is verified immediately, and the attempt is marked ready in the **same statement** that
   verifies it. If the check fails, the statement raises and the mark is never written.
3. The prior-state read is recorded only when the attempt is marked ready. Without the mark the record
   stays `<nonce>:unset`, which every read treats as unknown.
4. Stage 3 reads the state **once** and uses that one result both for the record and for the refusal,
   so the two cannot disagree. The record is a marker, `<nonce>:ok` or `<nonce>:missing`.
5. The verdict requires the success marker **exactly** — `<nonce>:ok` for this attempt — not "any value
   other than unset". A record on the same nonce carrying anything else is not a success.

**The finished mark is read twice, independently, before it is written.** `nazra.runner_finished` is
read into `nazra.runner_finished_before` in one statement and into `nazra.runner_finished_now` in a
second, separate statement; the verdict reads both and writes the mark afterwards. Nothing depends on
the order in which one statement's expressions are evaluated: no statement both reads and writes the
same setting.

Both reads are stored as `<nonce>:<value>`, and the verdict requires **both tags to be this attempt's
and the two values to agree**. A snapshot that is missing, that carries an older attempt's nonce, or
that disagrees with the second read is not proof of anything: the verdict prints `UNKNOWN: the finished
snapshot is not proven to be this attempt's — nothing is claimed` or `UNKNOWN: the two reads of the
finished mark disagree, so neither is trusted — nothing is claimed`, and `APPLIED OK` is not available.
The agreement is what shows the snapshot is fresh rather than a leftover that happens to carry the same
nonce. That is what keeps the verdict's own correctness from resting on stage 0: stage 0 is what stops
the migration, the verdict row is what decides what may be claimed about the run, and each has its own
guard.

**Two states, kept apart.**

- **A retry after a completed verdict.** The snapshot already equals this attempt's nonce, so the
  verdict for it was already recorded. The verdict prints `UNKNOWN: the verdict for this attempt was
  already recorded, so this row cannot prove anything now — it is single-use; nothing is claimed`, and
  stage 0 refuses the same nonce inside the transaction. **The verdict row is single-use**: it records
  its own use, and a second run of it cannot produce a verdict about anything. The line says what it
  can see — that a verdict for this nonce already exists — and makes no claim about the original
  attempt.
- **An attempt that stopped before its in-transaction check.** The nonce was never finished, but the
  attempt recorded no confirmation from inside its transaction, so the record is still
  `<nonce>:unset`. The verdict says `INCOMPLETE: no confirmation was recorded from inside this
  attempt's transaction — the record is still <nonce>:unset; nothing is claimed about this attempt`.
  That line is about the **record**, not about whether the check ran: the row cannot tell those apart
  and does not claim to. It is not the same thing as a retry, and it is not reported as success.

**The limit of the reuse test.** Run (o) covers a retry after a verdict row has run. It does **not**
cover a run that committed and then stopped before the verdict row: there the finished mark is absent,
so the snapshot tags an empty value, and nothing in the file proves that re-running it on the same
session is safe. The absence of a finished mark means "no verdict was recorded for it", not "the attempt
did not happen". What such a run can still not do is produce `APPLIED OK` without a snapshot tagged with
its own nonce (runs (q) and (r)).

A record with an older nonce, the literal `<nonce>:unset`, an empty value or a missing value is
**unknown** — none of them is read as success. When the in-transaction record is absent or comes back
with another attempt's nonce, the verdict says **not recorded**, not "the stage did not run": the row
cannot tell those apart and does not claim to.

**The limit of that, stated plainly.** Nonce matching excludes a record left by an older attempt **once
a new attempt has genuinely started** — that is, once the setup has run and drawn a new nonce. It does
**not** prove that a new start happened: if the whole setup block is skipped and the session still
holds an earlier attempt's consistent values, the nonce is the old one and matching proves nothing. What
covers that case is the finished mark from part 5 — a nonce that has already produced a verdict cannot
start another attempt — and the two tests (n) and (m) below. **The test of a partly-failed setup is not
proof that every possible failure at the start of an attempt is closed.** It shows the one failure that
was injected.

**Where the guarantee comes from.** The rollback on a failed check is the **server's** behaviour, not
the runner's: an exception aborts the transaction and PostgreSQL turns a COMMIT on an aborted
transaction into ROLLBACK. It holds under two conditions, and both are part of how the file must be
run: **one session**, and a **preserved transaction boundary** — the editor must not commit between
statements and must not wrap the file in its own transaction.

**The run method is part of the guarantee, not a formality.** The setup has to be verified and its
errors must not be ignored: a run that skips the setup block, or swallows the error it raises, is not a
run this file can make any claim about. **Sending the file once is not evidence that the editor
executed the setup**; only the verdict row is, and only for the attempt whose nonce it names.

**A named run path, and how it is verified.** A run path counts only when all four of these are true,
and each of them is checked rather than assumed:

1. **one database session — new, and verified to be the one that ran the file**;
2. **the whole file, at the certified fingerprint** — not a selection of it, not a rewritten copy;
3. **the transaction boundary preserved** — no commit between statements, no wrapper of the client's own;
4. **an actual stop at the first error**, with that error or the verdict row shown.

**The certified path, named with its command.** The run path this package is certified on is `psql`
with these settings, running the file whole:

    psql -X -q -v ON_ERROR_STOP=1 -d <db> -f ops/run/20261224190000_runner.sql

`-X` ignores any `psqlrc`, so no local setting joins the session; `-q` keeps the output to the results;
`-v ON_ERROR_STOP=1` is the actual stop at the first error, and here it is the **client** that stops,
not the server; `-f` sends the whole file over the one connection that `-d` opens, statement by
statement, with no wrapper of its own. Nothing else is passed: no `-c`, no `--single-transaction`, no
`BEGIN`/`COMMIT` around it. This exact path was exercised on the restore of the 24 Dec snapshot under
the four conditions above; the readings are run (u) in the table below.

**What that exercise showed, and what it did not.** The backend pid read at the start of the
invocation and at the end was the same one (1080), and a second invocation opened a different one
(1093): the session was single and new, and the pid is not a constant the file can print by itself. The
file's sha256 before and after the run was unchanged (`2c28731a...`, 71,313 bytes). The verdict row
printed `APPLIED OK` on its own nonce, and the verification script that followed read 36 PASS, 0 FAIL.
The second invocation, over the applied state, exited 3 with `ERROR: RUNNER: already applied, nothing to
do`, printed **no verdict row at all**, and left the state unchanged: that is the stop at the first
error, measured on this path and not inferred.

**Those two readings support the test, not the editor.** A stable pid and an `exit=3` with no verdict
row say something about the client that was measured. They say nothing about the dashboard SQL editor,
which stays outside the certified path until it is exercised the same way, under the same four
conditions, on a test database.

**The evidence has to come from that same run path, on a test database** — not from presenting the file
in full and calling it verified. Until a path has been exercised that way, it is not a certified run
path, and no result measured elsewhere transfers to it.

**What the extra defences are, and are not.** A time anchor on the setup is **not proof that the setup
ran**; it is an operational note about when an attempt ran, not a guarantee that the attempt's setup
took. A residue check is **additional defence, not a substitute** for a new session or for stopping at
a refusal. Neither of them turns an unverified path into a verified one.

**Which line you see depends on the client.** A client that stops at the first error shows the
exception and nothing else; a client that keeps going ends on the verdict row. The choice between them
is the client's, not the file's.

**What the verdict row measures, exactly.** Its own predicate is the state check it carries: the guard
function `public.activity_logs_append_only()` exists; the three guard triggers exist and are enabled;
the redaction trigger exists; the role `nazra_retention` exists with `NOLOGIN` + `NOINHERIT`;
`authenticated` holds no UPDATE, DELETE or TRUNCATE on the table; the three retention functions exist.
On top of that it reads three session records and requires their nonce to match. That is the whole of
its evidence, and the eleven lines below are computed from nothing else — the five state lines
(`NOT APPLIED`, `ALREADY APPLIED`, `APPLIED OK`, `INCOMPLETE`, `PRESENT, NOT BY THIS RUN`) and the six
`UNKNOWN` lines.

**The four readings in the test table are a different measurement.** "Rows, triggers, guard function,
policies" are what the **separate verification** reads, in a new session, after the run — they are not
the verdict row's predicates and none of them appears in its output. The verdict row does not prove that
this attempt installed **every** definition the migration creates: grants, role attributes, function
bodies and policy expressions are outside its predicate. The verify script reviews that drift, and it
reads more than the runner does. The state can also differ between the two reads, because the verdict
row runs after COMMIT and the verification later still.

**`APPLIED OK` is a scoped claim, not a guarantee.** It says: the prior record for this attempt said
absent, the state is present now, and this attempt's own transaction recorded `<nonce>:ok` before
COMMIT. It does not say that every object the migration creates is correct, that no other session
changed anything, or that the separate verification will pass.

**"No permanent change" is not "no change at all".** A refused run leaves session settings and a
`pg_temp` function behind in that session, and the pre-transaction statements have already run. What the
tests below establish is that nothing **permanent** changed — the four readings — not that the session
is untouched.

The middle section is the migration file unchanged: its sha256 (`c427aed9...`) can be recomputed from
the runner alone by taking the 52,846 bytes that start immediately after the marker line
`-- === 52,846 bytes, sha256 c427aed9...` — byte offset 9748 in the current runner — and it must equal
the migration file's own hash. Checked when the file was generated, and again on the pushed bytes by
fetching the raw file and hashing that slice.

**What was measured, and what was not.** Everything below was measured **on a restore of the 24 Dec
snapshot**, with `psql`, using three clients:

- `psql -X -q -c "$(cat runner.sql)"` — one batch. It keeps only the last statement's result, and the
  **server** stops processing the rest of the batch at the first error;
- `psql -X -q -f runner.sql` — every statement sent on its own, so it **continues past errors**. Several
  `-f` files in one `psql` invocation share one connection, which is how the same-session runs below
  were made;
- `psql -X -q -v ON_ERROR_STOP=1 -d <db> -f ops/run/20261224190000_runner.sql` — the certified path, run
  in one new session with the whole file and no wrapper. It is the only client here that both sends the
  file statement by statement and stops at the first error; run (u) below is its measurement, and the
  raw stdout and stderr of both of its invocations are kept with the test record.

The **dashboard SQL editor is NOT a certified run path, and it was not measured.** It is named in the
runbook as the place the file is pasted, but its behaviour — session reuse, how it splits statements,
whether it commits between them, what it shows on error — is unverified here, so nothing in this section
is evidence about it, and its results are not transferable to it. Nothing in this section is a statement
about the published database or about any environment other than that restore either.

**Two privileges on the published database are not verified here, and they are worth reading before the
file is run there.** This package never ran against the published database, so two things about the
account that would run it there are unverified: its **ownership of `public.activity_logs`** (the
triggers and policies are created on that table, so the account has to be able to alter it), and its
**right to create or alter the role `nazra_retention`**, which is cluster level and shared with the
audit_trail package (section 17). Both can be read there without touching a row.

**If either is missing, the run fails safely.** The first statement that needs the privilege raises,
`ON_ERROR_STOP` stops the client there, no verdict row is printed, and nothing permanent changes,
because the work sits inside the transaction and it is the server that aborts it, turning the COMMIT
into a ROLLBACK. That shape was measured on the restore for a refusal raised inside the transaction
(stage 0's `already applied`, run (u2) above: `exit=3`, the error shown, no verdict row, state
unchanged), not for a privilege error specifically; a privilege error takes the same path because it is
the same abort, and what it would leave behind is a session holding a `pg_temp` function and four
settings, which is what a refused run already leaves.

**The raw evidence travels with the approval.** The exact commands and the unedited stdout and stderr of
both invocations, plus the verification output, are kept with the test record; they are not among the
five delivery files, and nothing in them is a claim about the published database.

**"The run ended on an error and no verdict row appeared" is not evidence that the client stopped.**
It can equally be the server refusing to execute the rest of a multi-statement batch.

**Measured on the restore.** "State afterwards" is the separate verification reading, not the verdict
row's own predicate.

| run | client | last line of output | exit | state afterwards (separate reading) |
| --- | --- | --- | --- | --- |
| (a) clean 24 Dec state | `-c` | `APPLIED OK: ...` | 0 | 232 rows, 5 triggers, guard present, 6 policies; verify passes 36 of 36 |
| (b) re-run over the applied state | `-c` | `ERROR: RUNNER: already applied, nothing to do` | 1 | 232 rows, 5 triggers, guard present, 6 policies |
| (c) clean state, deliberate `select 1/0;` before `COMMIT` | `-c` | `ERROR: division by zero` | 1 | 232 rows, 1 trigger, no guard function, 6 policies |
| (d) the same failing file | `-f` | `NOT APPLIED: the guard function public.activity_logs_append_only(); 3 enabled guard triggers (found 0); the redaction trigger activity_logs_redact; the closed UPDATE/DELETE/TRUNCATE grants for authenticated; the three retention functions` | 0 | 232 rows, 1 trigger, no guard function, 6 policies |
| (d2) failure after the migration bytes and before stage 3 | `-f` | `NOT APPLIED: ...` | 0 | 232 rows, 1 trigger, no guard function, 6 policies |
| (e) already-applied state | `-f` | `ALREADY APPLIED: ...` | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (f) prior-state read broken on purpose | `-f` | `UNKNOWN: the prior state could not be read — nothing is claimed` | 0 | 232 rows, 1 trigger, no guard function, 6 policies |
| (g) in-transaction record removed | `-f` | `PRESENT, NOT BY THIS RUN: ...` | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (h) one connection: clean, then applied, then broken prior-state read | `-f` x3 | `APPLIED OK` … `ALREADY APPLIED: ...` … `UNKNOWN: the prior state could not be read — nothing is claimed` | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (i) one connection: applied, state dropped, broken prior-state read | `-f` x3 | `APPLIED OK` … `UNKNOWN: the prior state could not be read — nothing is claimed` | 0 | 232 rows, 1 trigger, no guard function, 6 policies |
| (j) the same shape, second attempt is the full file | `-f` x3 | `APPLIED OK` … `APPLIED OK` | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (k) one connection: attempt 1 applied, state dropped, attempt 2 fails before `COMMIT` | `-f` x3 | `APPLIED OK` … `NOT APPLIED: ...` | 0 | 232 rows, 1 trigger, no guard function, 6 policies |
| (l) **partial** setup failure — the setup never took (`nazra.runner_pre` never initialised); this is one injected failure, not every possible one | `-f` | `UNKNOWN: the session setup did not take — nothing is claimed`; `APPLIED OK` appears nowhere (grep count 0) | 0 | 232 rows, 1 trigger, no guard function, 6 policies |
| (m) in-transaction marker on the same nonce but not `ok` | `-f` | `PRESENT, NOT BY THIS RUN: ... the in-transaction record for this attempt is <nonce>:pending, which is not this attempt's success mark ...`; `APPLIED OK` appears nowhere (grep count 0) | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (n) one connection: attempt 1 complete, then a second attempt with the whole setup block skipped — the session still holds attempt 1's consistent values | `-f` x2 | `APPLIED OK` (attempt 1) … `UNKNOWN: the verdict for this attempt was already recorded ... it is single-use; nothing is claimed` (attempt 2) | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (o) retry after a completed verdict: the full run, then the verdict row twice on the same connection | `-f` x3 | `APPLIED OK` … `UNKNOWN: the verdict for this attempt was already recorded ... it is single-use` … the same line again | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (p) an attempt that stopped before its in-transaction check: the file without stage 3, then the verdict row | `-f` x2 | `INCOMPLETE: no confirmation was recorded from inside this attempt's transaction — the record is still <nonce>:unset ...` … then `UNKNOWN: the verdict for this attempt was already recorded ...` | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (q) the snapshot statement removed, clean state, client continues | `-f` | `UNKNOWN: the finished snapshot is not proven to be this attempt's — nothing is claimed`; `APPLIED OK` appears nowhere (grep count 0) | 0 | 232 rows, 5 triggers, guard present, 6 policies (the migration did apply; the verdict refused to claim it) |
| (r) one connection: attempt 1 complete, state dropped, attempt 2 with the snapshot statement removed — the session still holds attempt 1's tagged snapshot | `-f` x3 | `APPLIED OK` (attempt 1) … `UNKNOWN: the finished snapshot is not proven to be this attempt's — nothing is claimed` (attempt 2) | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (s) one connection: attempt 1 complete, then attempt 2 with the setup skipped **and the second read removed** — the same nonce is reused and the session holds an old snapshot carrying it | `-f` x2 | `APPLIED OK` (attempt 1) … `UNKNOWN: the two reads of the finished mark disagree, so neither is trusted — nothing is claimed` (attempt 2) | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (t) **limit, not a guard**: a client that runs only part of the file — setup skipped **and both reads skipped** | `-f` x2 | `APPLIED OK` … `APPLIED OK` (the second is not earned; see the paragraph below) | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (u) **the certified path**: `psql -X -q -v ON_ERROR_STOP=1 -d restore -f ops/run/20261224190000_runner.sql`, one new session, whole file, no wrapper, clean 24 Dec state | `-f` + `ON_ERROR_STOP=1` | `APPLIED OK: the state was not applied before this run, and it is applied now, in this transaction`; pid 1080 at the start and 1080 at the end; runner sha256 `2c28731a...` (71,313 bytes) unchanged before and after; verify that followed: 36 PASS, 0 FAIL | 0 | 232 rows, 5 triggers, guard present, 6 policies |
| (u2) the same path over the applied state: does the client really stop? | `-f` + `ON_ERROR_STOP=1` | `ERROR: RUNNER: already applied, nothing to do`; new session pid 1093; **no verdict row printed**, and the statement after the file never ran | 3 | 232 rows, 5 triggers, guard present, 6 policies |

**The count, once, and what it counts.** Five **state lines** — `NOT APPLIED: <what is missing>`,
`ALREADY APPLIED: ...`, `APPLIED OK: ...`, `INCOMPLETE: no confirmation was recorded from inside this
attempt's transaction ...`, `PRESENT, NOT BY THIS RUN: ...` — plus six **`UNKNOWN` lines** — `no attempt
nonce was recorded`, `the session setup did not take`, `the finished snapshot is not proven to be this
attempt's`, `the two reads of the finished mark disagree`, `the verdict for this attempt was already
recorded ... it is single-use`, `the prior state could not be read`. That is **eleven messages in six
families**, and it is the whole set the verdict row can print.

An earlier count in review said five families and seven messages, and intermediate revisions of these
notes said nine and ten; the file as it stands prints six families and eleven messages. This list is
taken from the code, line by line, and every other count in these notes has been made to match it.

**How many times the state is read.** In a run with a counting wrapper around the check: 2 calls in
total with stage 3 present (the prior read and stage 3's), 1 call with stage 3 removed — so stage 3
contributes exactly one read, the one it uses for both the record and the refusal. The verdict row does
not call the check at all; it carries its own copy.

What each test closes: (f) no answer means no claim; (d) and (d2) a constant verdict cannot survive a
rolled-back transaction; (g) and (m) present-without-a-confirmed-marker is not "applied by this run";
(h) three consecutive attempts on one connection give three different correct lines; (i) an earlier
attempt's records cannot stand in for this one's; (j) a fresh nonce still applies when the state really
is absent; (k) a failed attempt after a successful one is judged non-success; (l) a setup that did not
take refuses; (n) a completely skipped setup cannot reuse an earlier attempt's finished nonce; (o) a retry after a
completed verdict is refused and says so; (p) an attempt that stopped before its in-transaction check is
reported as `INCOMPLETE`, not as a success and not as a retry; (q) and (r) a snapshot that is missing or
carries an older attempt's nonce cannot produce `APPLIED OK`, even when the state really is applied;
(s) a snapshot carrying this attempt's nonce but left by an earlier attempt is caught by the two reads
disagreeing; (u) the certified path, exercised as it will be run, gives one verdict row from one session
with the file unchanged, and the verification that follows passes 36 of 36; (u2) the same path over an
applied state stops at the first error, prints no verdict row, and leaves the state as it was.

**Run (t) is the measured limit.** A client that executes only part of the file — skipping the setup
**and** both reads — leaves nothing fresh to read, so the verdict computes its line from values an
earlier attempt left, and the second `APPLIED OK` above is not earned. No tested client behaves that
way: `psql -c` runs the batch or stops at the first error, `psql -f` runs every statement, and the
editor is handed the whole file. What the file cannot do is detect a client that silently drops
statements; that case is outside what an SQL file can defend against, and it is recorded here rather
than claimed away. The `-f`
exit code of 0 in (d) to (n) is exactly why the row, and not the exit code, is the evidence there.

**How it has to be run** (part of the instruction, not a footnote): the whole file, at the certified
fingerprint, in **one session that is verified as the one that ran it**, with **no outer wrapper** (no
`BEGIN`/`COMMIT` of your own, no per-statement commit), **stopping at the first error**, with that error
or the verdict row **shown** — the setup block included, its error not ignored. Those are the four
conditions above, and they are what make the transaction boundary real; stage 0, stage 3 and the verdict
row also use a `pg_temp` function and four session settings, which live for the session. If the run
splits across sessions, the verdict row fails loudly or says `UNKNOWN`.

**One client is certified, and only one.** `psql` with `-X -q -v ON_ERROR_STOP=1 -d <db> -f
ops/run/20261224190000_runner.sql` is certified: it was exercised under the four conditions on a test
database, and run (u) is that measurement. `psql -c` and plain `psql -f` were measured too, but they
are not the certified path, because neither one both sends the whole file over one connection and stops
at the first error. The **dashboard SQL editor is not certified and was not measured**: nothing here is
evidence about it, and a run path becomes certified only by being exercised that way on a test database.

## 19. `20261224195000_audit_retention_gate_session_user.sql` is superseded and must not run

That file came from an earlier round, was committed to a dead `audit-*` branch, and fixed the
audit_trail gate's `current_user` problem by hand. audit_trail **v8** now carries that fix itself,
with the shared-role handling this package expects (a missing `nazra_retention` is a refusal, not an
error). Applying the old file after v8 would replace a newer guard with logic that predates the
shared-role rules, so it is **excluded from the run order**, not merely "not used".

How that is checkable, rather than a claim:

| check | how |
| --- | --- |
| the file is not in this package's delivery | this branch carries five delivery files and none of them is it. The `compare` page says five files changed; that page is a comparison of this branch against `c937f3ee`, not a sixth deliverable |
| it is not on `main` | `git log --oneline -- supabase/migrations/20261224195000_audit_retention_gate_session_user.sql` on `main` returns nothing |
| the logic actually installed is v8's | verify check 25 reads the source of **`public.audit_trail_append_only()`** — the real v8 guard, not `audit_retention_allowed()` (that function does not exist in v8; an earlier version of this check looked for it and printed a misleading NOTE even when audit_trail was installed). The check strips comment lines first, because v8's comments mention `current_user` to explain why it is not used, then fails if the code mentions `current_user`, or lacks `session_user` or `to_regrole`. The NOTE now appears only when `public.audit_trail` does not exist at all |
| if the file ever appears in a migrations directory | it is deleted, not applied; a migration directory that contains both it and the v8 file is a defect in the branch, not a choice |

## 20. No row identifier from the export appears in any of these files

The verify script generates the identities it needs inside its own transaction: three users in
`auth.users` with matching `profiles`, two tenants, and the memberships that make
`get_current_tenant()` and `is_active_member()` answer for them. The values come from
`gen_random_uuid()` and are rolled back with everything else, so a run leaves no user and no tenant
behind. The migration header describes the export by shape ("226 of 232 rows under the single tenant
the export carries") instead of naming that tenant's id.

Why it matters: these files are read outside the database, on a review branch that a third party
reads. A row id from a production snapshot is data, not documentation, and it does not belong in a
file that only needs to say what the data looked like. Check: `grep -E
'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'` over the five delivery files returns nothing.
