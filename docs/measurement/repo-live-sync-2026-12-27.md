# Repo ↔ published database: the function, trigger and payment gap (2026-12-27)

Read-only measurement of the published database plus a from-scratch build of `main`. No write went
to the published database; nothing was merged and nothing was deployed.

## Baseline and how it was measured

| | published database | `main` built from scratch |
|---|---|---|
| functions (public · private · v20_preflight_schema) | 264 | 233 → **268** after this branch |
| triggers (all schemas) | 307 | 309 → **307** after this branch |
| tables/views (public · private) | 132 | 132 |

* Published side: catalog read over the pooler on 2026-12-27 09:40 EET, `default_transaction_read_only=on`,
  `pg_get_functiondef()` / `pg_get_triggerdef()` / `pg_attribute` per object.
* Repo side: a throwaway PostgreSQL 16 cluster, a Supabase-shaped bootstrap (roles, `auth` schema and
  `auth.uid()`, `storage` schema, `cron` and publication stubs), then the 281 migrations in filename
  order. The build runs in about five seconds, so it can be repeated after every change.
* Comparison key: `schema · name · identity arguments`. Bodies are compared as `md5` of `prosrc` with
  whitespace runs collapsed to one space, so a re-indented copy still counts as the same body. Each
  migration header carries `sha256` of the same normalized body, which is recomputable from the file.

### Two builds, same answer

The build is not clean, and the numbers above have to be read against that. Two runs:

* **Build A — the repo as it stands.** 286 migration files; 5 of them abort partway. All five abort on
  something the throwaway cluster cannot provide: three database extensions that are not installable
  there, and one file whose own acceptance check depends on the platform's default privileges. The
  statements after the abort in each file never ran.
* **Build B — the same files with only those extension statements skipped.** 1 file still aborts (a
  function call the skipped extension would have provided). Everything else runs.

Both builds give the same comparison: **0 functions live-only, 0 triggers live-only, 4 functions
repo-only, 1 body different.** So the partial build does not change the result, for a reason that
holds generally: a file that aborts can only make the build *smaller*, and a smaller build can only
produce *more* live-only objects, never fewer. A live-only count of zero measured on the smaller
build therefore holds for the larger one too.

What is still unverified is the opposite direction: objects the five files would have created *after*
their abort point, which the published database may or may not have. They do not affect the
live-only count, and they are listed under "not measured" below.

The payment contract test ran on Build A. Its subject — the enum and the two payment tables — comes
from files that apply successfully in both builds, so the test is measuring what it claims; it was
re-run on the build that carries this branch's final state and passes there too.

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
