# Repo ↔ published database: the function, trigger and payment gap (2026-12-27)

Read-only measurement of the published database plus a from-scratch build of `main`. No write went
to the published database; nothing was merged and nothing was deployed.

## Baseline and how it was measured

| | published database | `main` built from scratch |
|---|---|---|
| functions (public · private · v20_preflight_schema) | 264 | 233 → **268** after this branch |
| triggers (all schemas) | 307 | 309 → **297** after this branch |
| tables/views (public · private) | 132 | 132 |

* Published side: catalog read over the pooler on 2026-12-27 09:40 EET, `default_transaction_read_only=on`,
  `pg_get_functiondef()` / `pg_get_triggerdef()` / `pg_attribute` per object, saved once as
  `live_functions.jsonl` / `live_triggers.jsonl` / `live_cols.jsonl`.
* Repo side: a PostgreSQL 16 cluster shaped like the platform (roles, `auth` schema with
  `auth.uid()`, `storage` schema, `cron` and publication stubs, and the platform's default sequence
  privileges), then the migration files in filename order. **Each build is compared with the saved
  catalog on its own** — the harness loads the catalog and that build's dump and prints
  `live=<catalog size> repo=<build size>`; no build is compared with another build.
* Comparison key: `schema · name · identity arguments`. Bodies are compared as `md5` of `prosrc` with
  whitespace runs collapsed to one space. Each migration header carries `sha256` of the same
  normalized body, recomputable from the file.

### The build now runs to the end

The build used to stop partway: five migration files aborted on things the environment does not
provide, and the statements after each abort never ran. That is fixed at the source rather than
skipped — the four files that required a database extension now guard the extension and carry on,
because none of them needs it to create the schema (the extension is only called at run time), and
the fifth was an environment fidelity problem in the harness, not in the migration.

| build | files run | files failed |
|---|---|---|
| `main` before this branch | 275 | 5 |
| `main` + this branch, before the extension guards | 281 | 5 |
| `main` + this branch, extension statements skipped in a copy | 285 | 1 |
| **`main` + this branch, as committed** | **286** | **0** |

The four files touched, and what each one now does instead of aborting:

| file | why it aborted | what it does now |
|---|---|---|
| `20260331173504_…` | trailing `CREATE EXTENSION pg_cron`, unused by the file | guarded: notice if absent, nothing depends on it |
| `20260514055529_…` | the file is a cron schedule | guarded: extension and `cron.schedule` both notice and skip |
| `20260505222500_…` | `CREATE EXTENSION pgcrypto` | guarded; the one-time encrypt step returns early when there is nothing to encrypt, and refuses loudly when rows exist and pgcrypto does not |
| `20261204240000_…` | `CREATE EXTENSION pg_trgm` before the definer sweep | guarded; the sweep now runs, the extension is only called at run time |
| `20261210400000_…` | its own acceptance check on sequence privileges | unchanged — the harness now reproduces the platform's default sequence privileges, which is what the check was written against |

None of these changes a body that the published database runs: the functions in those files keep
their text, and the comparison after the change is the same as before it.

### What a clean build still does not contain

Four objects exist only in the repo, and one only in the published database. Each has a reason, and
none is a function the app calls on the published side without a fallback:

* repo only: `_has_posted_journal(text,uuid)` (superseded by the three-argument form),
  `_resolve_open_period` and `touch_tenant_appearance` (parts of features not deployed),
  `save_role_field_permissions` (called by the permissions page, which handles "not found"; the
  feature does not work on the published database), the tables `field_catalog` and
  `tenant_appearance`, and the trigger `tenant_appearance_touch`.
* published only: `_backfill_20261205_sales_role`, a one-off backfill artifact from 2026-12-05. It is
  not part of the schema and this branch does not create it; a from-scratch build should not carry a
  scratch table from one production backfill.

## What this branch changes

The files are new files; the effect on a build from scratch is **not** zero, and is meant not to be.
Two of them change what a fresh build produces: the 29 duplicate tenant-default triggers stop being
created, and the invoice-payment method list becomes one list instead of four values in the repo and
five in production. Both changes move the build *towards* the published database, and both are
visible in the before/after counts above rather than buried.

| file | what it does |
|---|---|
| `20261227115000_sync_live_tables.sql` | adds `public.migration_log` and the two `user_limit_overrides` columns (`cleared_at`, `suspended_at`) a build from scratch was missing |
| `20261227120000_sync_live_functions_missing.sql` | the 35 functions that ran only on the published database, with the live body and the live grants |
| `20261227121000_sync_live_function_bodies.sql` | the 14 bodies where the published database was the newer side |
| `20261227122000_sync_live_triggers_missing.sql` | the 18 triggers that ran only on the published database |
| `20261227123000_drop_duplicate_tenant_triggers.sql` | drops the 29 duplicate `trg_set_tenant_id` triggers and `on_profile_created_assign_tenant` |
| `20261227130000_payment_method_contract.sql` | one list for the invoice-payment methods, asserted against the enum |
| `src/domain/payments/paymentMethods.ts` · `supabase/functions/_shared/payment-methods.ts` | the one list, app side and Edge side |
| `supabase/tests/payment_method_contract.sql` · `src/__tests__/unit/domain/paymentMethods.test.ts` | the five values, an unknown value, and the drift guard |

Result of the build after these files: **0 functions live-only, 0 triggers live-only, 0 trigger
bodies different, 1 function body different on purpose** (below). Counting is on this branch as
committed: 15 of the 16 divergent bodies are replaced with the published body, and the one that
remains is the stricter one the repo keeps.

## Every function that was not the same on both sides

| function | state before | verdict |
|---|---|---|
| `public._assert_cash_register(p_tenant uuid, p_register uuid)` | live only | added by 20261227120000 |
| `public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid)` | live only | added by 20261227120000 |
| `public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)` | live only | added by 20261227120000 |
| `public.activity_logs_append_only()` | live only | added by 20261227120000 |
| `public.activity_logs_identifying_keys()` | live only | added by 20261227120000 |
| `public.activity_logs_redact()` | live only | added by 20261227120000 |
| `public.activity_logs_redact_row(p_row jsonb)` | live only | added by 20261227120000 |
| `public.activity_logs_retention_allowed()` | live only | added by 20261227120000 |
| `public.activity_logs_secret_keys()` | live only | added by 20261227120000 |
| `public.activity_logs_sensitive_keys()` | live only | added by 20261227120000 |
| `public.approve_expense_posted(p_expense_id uuid)` | live only | added by 20261227120000 |
| `public.audit_masked_keys()` | live only | added by 20261227120000 |
| `public.audit_redact_row(p_row jsonb)` | live only | added by 20261227120000 |
| `public.audit_sensitive_keys()` | live only | added by 20261227120000 |
| `public.audit_trail_append_only()` | live only | added by 20261227120000 |
| `public.audit_trail_redact()` | live only | added by 20261227120000 |
| `public.backfill_activity_logs_redaction()` | live only | added by 20261227120000 |
| `public.block_client_expense_status_change()` | live only | added by 20261227120000 |
| `public.create_payment_posted(p_payload jsonb)` | live only | added by 20261227120000 |
| `public.force_client_expense_pending()` | live only | added by 20261227120000 |
| `public.guard_payment_customer_matches_invoice()` | live only | added by 20261227120000 |
| `public.migration_log_append_only()` | live only | added by 20261227120000 |
| `public.migration_log_stamp()` | live only | added by 20261227120000 |
| `public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer)` | live only | added by 20261227120000 |
| `public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer)` | live only | added by 20261227120000 |
| `public.record_payment_posted(p_payment_id uuid)` | live only | added by 20261227120000 |
| `public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer)` | live only | added by 20261227120000 |
| `public.settle_invoices_atomic(p_payload jsonb)` | live only | added by 20261227120000 |
| `public.sync_payment_cash_movement()` | live only | added by 20261227120000 |
| `public.ulim_effective(_override numeric, _role numeric)` | live only | added by 20261227120000 |
| `public.ulim_guard_customer_credit_ceiling()` | live only | added by 20261227120000 |
| `public.ulim_guard_invoice_ceiling()` | live only | added by 20261227120000 |
| `public.ulim_is_service_call()` | live only | added by 20261227120000 |
| `public.ulim_state(_override numeric, _role numeric)` | live only | added by 20261227120000 |
| `v20_preflight_schema.object_state(p_kind text, p_name text, p_identity text)` | live only | added by 20261227120000 |
| `private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `private.state_log_trg()` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.create_journal_for_delivery_note(_delivery_id uuid)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.create_journal_for_goods_receipt(_receipt_id uuid)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.ensure_credit_note_posting_accounts()` | body differs | published is narrower (tenant match only); the repo body would also adopt a shared account with tenant_id NULL |
| `public.ensure_logistics_posting_accounts()` | body differs | published is the working one — the repo body names a type (normal_balance_type) the database does not have, so a deploy would break the account setup |
| `public.get_user_limits(_user_id uuid)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.is_tenant_member(_user_id uuid, _tenant_id uuid)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.prevent_posted_payment_mutation()` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.purge_old_audit_records()` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public.save_role_section_permissions(_role_id uuid, _changes jsonb)` | body differs | repo newer — keep repo (guard on section names), applying it to the published database is a behaviour change for review |
| `public.save_user_limits(_user_id uuid, _limits jsonb)` | body differs | published newer — repo aligned to the published body (20261227121000) |
| `public._has_posted_journal(_source_type text, _source_id uuid)` | repo only | not deployed; left in place, see the notes |
| `public._resolve_open_period(_tenant_id uuid, _date date)` | repo only | not deployed; left in place, see the notes |
| `public.save_role_field_permissions(_role_id uuid, _changes jsonb)` | repo only | not deployed; left in place, see the notes |
| `public.touch_tenant_appearance()` | repo only | not deployed; left in place, see the notes |

## The payment contract

Before: `main` typed the method as `'cash' | 'credit_card' | 'bank_transfer' | 'check'` in the Edge
function and in `secureOperations`, with no run-time check; the published database stores the enum
`public.payment_method` = `cash · bank_transfer · credit · advance_payment · installment`, and the
deployed Edge function rejects anything else with `PAYMENT_METHOD_INVALID`. A deploy from `main`
would therefore have broken `credit`, `advance_payment` and `installment`, and answered a bad value
with a Postgres `22P02` instead of a 400.

After: one list (`INVOICE_PAYMENT_METHODS`) in `src/domain/payments/paymentMethods.ts`, mirrored in
`supabase/functions/_shared/payment-methods.ts` because a Deno function cannot import from `src/`.
The form schema (`paymentSchema`, `invoiceFormSchema`), the dialog's select and the API types read
it; the Edge function checks it at run time before the RPC. A unit test fails if the two copies
drift apart. `supabase/tests/payment_method_contract.sql` asserts the enum carries exactly those
five values, that `public.payments` refuses a value outside them, and that `public.expenses` keeps
its separate three-value domain (`cash · bank · card`, from `20260121003341`) — the two are not the
same list and the expense one must not be widened by this work.

## Deliberate differences left in place

* `public.save_role_section_permissions` — the repo body is stricter: it refuses a permission row
  whose section the screen does not carry. Applying it to the published database is a behaviour
  change, so the repo keeps it and the difference stays visible and countable. The merge carries the
  repo body; the published database keeps its own until that change is decided.
* `public.ensure_credit_note_posting_accounts` — the repo body would also accept a shared account
  with `tenant_id IS NULL`; the published body requires the tenant's own row. Repo aligned to
  published.
* Four functions exist only in the repo: `_has_posted_journal(text,uuid)` (superseded by the
  three-argument form the published database runs), `_resolve_open_period` and
  `touch_tenant_appearance` (parts of features not deployed), and `save_role_field_permissions`,
  which `PermissionsPage` calls — that page already handles "function not found", but the feature
  does not work on the published database. Same for `restore_reference_contract` and
  `restore_table_contract`, called by the backup-restore path.
* `tenant_appearance_touch` on `public.tenant_appearance` — that table is a repo-only feature.

## Defects found while measuring — not fixed here

These are repo defects, not deliberate differences. They are recorded so they are fixed on their own
terms rather than quietly accepted as "the repo is different".

1. **The account-setup function depended on a type that exists nowhere.** The repo body cast to
   `normal_balance_type`; neither the published database nor a build from scratch has that type — only
   `balance_type` exists, and no migration creates the other one. So the repo body failed at run time
   in every environment, and the account setup could never work from the repo. This branch **adopts
   the published body**, which removes the defect from the build; the defect is recorded here so the
   intended improvement is not mistaken for something already delivered. Fixing it — if a distinct
   type is what was wanted — is its own item, on its own evidence.

## What is not measured here

* The five build failures in the throwaway cluster are environment stubs, not repo defects:
  `pg_cron`, `pgcrypto` and `pg_trgm` are not installable there, and
  `20261210400000_revoke_anon_on_public_sequences.sql` fails its own acceptance because the
  bootstrap does not reproduce Supabase's default privileges. Until they run on a real
  Supabase-shaped database, the objects those five files create are **unverified**.
* RLS policies, grants on tables and sequences, and function ACLs beyond the 35 new functions were
  not compared in this pass.
* `20261204240000_definer_sweep_pass2.sql` fails on the missing `pg_trgm`, so any `search_path`
  hardening it applies is unverified here.
* The SQL contract test was run on the from-scratch build: it passes, and its failure path was
  exercised by running it with a deliberately wrong expected list — the assertion fired, so the
  test can fail and is not a no-op.
* `src/__tests__/unit/domain/paymentMethods.test.ts` is written but **not run**: `npm ci` does not
  finish inside this environment, so the drift guard and the schema cases are unverified.
* Nothing in this branch was run against the published database; no merge, no deploy.

## Access-control pass (2026-12-27, same method, same build)

Catalog of RLS state, policies, table/column/sequence grants and default privileges, read from the
published database and from the clean build, compared per object.

| layer | published | build | difference |
|---|---|---|---|
| RLS enabled/forced | 132 tables | 133 tables | 1: `public.user_limit_overrides` has RLS **on** in production and **off** in the build |
| policies | 839 | 840 | 832 identical · 3 real logic differences · 4 production-only · 5 build-only |
| table grants | 132 | 133 | `anon` can read 0 tables on either side; `authenticated` read differs on 1 |
| column grants | 6 | 6 | identical |
| sequence grants | 9 | 9 | production: `anon` has USAGE on 8 of 9 · build: 0 of 9 |
| default privileges | 28 | 4 | the 24 missing are the platform's own (`supabase_admin`, `supabase_auth_admin`, storage/realtime/graphql) — not the repo's |

**The 344 policy "differences" are 3.** 341 of them were the role list written in a different order
(`[authenticated,anon]` vs `[anon,authenticated]`) — the same set. After normalising the expression
and comparing roles as a set, 832 of 839 are identical.

**The three real ones are all on `public.activity_logs`, and production is stricter in all three:**
deleting is `false` in production and allowed for the caller's own tenant in the build; updating is
`false` in production and allowed for the own tenant in the build; inserting requires
`user_id = auth.uid()` in production and accepts a null `user_id` in the build.

**Four policies exist only in production**, two of them blocking direct inserts into the cash-movement
and payment tables (the build has no such block) and two guarding the per-user limits table.

**`public.user_limit_overrides` is the weakest point found.** Production: RLS on, two policies, and
`authenticated` holds SELECT only. Build: RLS off, no policies, and `authenticated` holds
SELECT/INSERT/UPDATE/DELETE. On a fresh install any signed-in user could read and rewrite every
user's financial ceilings, across companies, and delete the rows.

**Sequences go the other way:** the repo revokes `anon` from all nine, production still exposes eight.

Recorded as deviations to be fixed on their own terms; none of them is changed by this branch.

## Deviations register (found by the access-control pass, none fixed here)

Each one is a separate fix item with its own evidence. "Build only" means the published database
already has the stricter version, so the risk is a fresh install, not today's production.

1. **`public.activity_logs` — three policies where the build is weaker than production.**
   delete: production `USING false`, build allows the caller's own tenant.
   update: production `USING false WITH CHECK false`, build allows the caller's own tenant.
   insert: production requires `user_id = auth.uid()`, build also accepts a null `user_id`.
2. **`public.cash_transactions` — no policy blocking a direct insert in the build.** Production
   carries one (`zzz_no_direct_cash_tx_insert`); the build has nothing.
3. **`public.payments` — the same block is missing.** Production carries `zzz_no_direct_payment_insert`.
4. **`public.user_limit_overrides` — RLS off in the build, on in production.** Production: RLS on,
   two policies, `authenticated` holds SELECT. Build: RLS off, no policies, `authenticated` holds
   SELECT/INSERT/UPDATE/DELETE, so a fresh install lets any signed-in user read and rewrite every
   user's financial ceilings across companies. This is the same subject as the open item already on
   the permissions package; the two records should be linked.

Table grants: 131 objects differ, and about 110 of them are the harness not reproducing the platform's
default table privileges (`authenticated` holds ALL in production, `adrw` in the build). The real
ones are the three tables above plus `audit_trail` (production SELECT only, build grants write).
`anon` can read no table on either side (0 of 132); production does carry grants on six views without
SELECT, which is inert but worth understanding before it is closed.

Sequences go the other way and belong to the permissions package, not to this branch: the repo revokes
`anon` from all nine, while production still exposes eight — that one is a live risk today.

## Roles: what the snapshot covers, and what it cannot support

| | published | build |
|---|---|---|
| roles | 16 | 9 |
| role memberships | 14 | 0 |
| role/database `SET` settings | 10 | 0 |

The seven production-only roles are the platform's (`pgbouncer`, `supabase_etl_admin`,
`supabase_privileged_role`, `supabase_read_only_user`, `supabase_realtime_admin`,
`supabase_replication_admin`, `supabase_storage_admin`). Five common roles differ in attributes, all
of them bootstrap simplifications — the most important being that **`postgres` is a superuser in the
build and is not one in production**.

**Consequence, stated as a limit:** any finding that depends on a role's attributes, memberships or
`SET` settings is **unverified** — in particular, privilege-escalation checks run against this build
are run as a superuser, which is not the published database's state. Everything above rests on the
catalog read at 2026-12-27 09:40 EET plus the role expansion at 09:50.
