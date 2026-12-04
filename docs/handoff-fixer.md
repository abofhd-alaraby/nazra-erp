# Handoff: Nazra copy, DB fixer (written 2026-12-04 ~13:00 Cairo)

## READ FIRST (updated 2026-12-04 14:05 Cairo by the second fixer)
Two P0s, measured on duturldzxmligtqhnzwx (every number inside BEGIN..ROLLBACK):
1. **Header authority hole.** `save_invoice_with_items` / `save_quotation_with_items` (SECURITY DEFINER, owner postgres) and direct
   POST/PATCH on `invoices` let a sales user set status=completed, payment_status=paid, paid_amount=total, created_by=admin
   (13:37 and 13:39). A sales user also replaced the lines of an invoice that has a posted journal (e1e3, 13:40: line 1 -> quantity 99, total 0).
   `trg_prevent_approved_invoice_mutation` only compares subtotal/total/tax/discount/customer/number and only when a posted journal exists.
2. **Privileged restore/owner path.** `guard_child_lines` exempts current_user postgres/supabase_admin, so every definer function and the RI
   cascade bypass it: deleting a parent deletes its frozen lines (service_role deleted a posted-journal invoice and its lines, 13:38).
   restore-backup itself runs as service_role (not postgres) and its two contract RPCs (`restore_table_contract`, `restore_reference_contract`)
   do not exist in the database, so restore stops at "Restore contract unavailable".
Other measured findings today: `post_document_atomic` let any signed-in user post a journal and freeze an invoice (13:50; FIX-082 applied 13:56:49,
authenticated/anon/PUBLIC can no longer execute it). `recalc_account_balance` rejected every service_role call (NOT_FOUND) since migration
20261204085000 (06:47): FIX-083 applied 13:58:11 (temporary: tenant check only when auth.uid() is not null). No real ledger was affected in this database
(real tenant has 0 documents; all documents are test data from 02:19-02:20 UTC).
**Still open and frozen on purpose:** `public._has_posted_journal` filters by `get_current_tenant()`, which is NULL for service_role, so
`trg_prevent_approved_invoice_mutation` is blind for service_role/cron: service_role can still change totals on an invoice that has a posted journal
(measured 13:57). Both are replaced by the single parent trigger in the plan, not edited. Use `private.has_posted_journal` in new designs.
Rule: no push to main (every push to main deploys Production in about 30 seconds). Work in a branch, review, then merge.
Rule: run `docs/measurement/smoke_posting.sql` after every migration (docs/migration-smoke-test.md).

## Rules (from Mohamed via main)
- NEVER touch the live Nazra app, its Supabase project (the project in `.env` in this repo, ref starts `npw...`, is the LIVE one: do not call it, even with the public key), or Lovable.
- Free tiers only. No payments. No 2FA. Do not message the user; report to main (Arabic).
- Any migration, even a hotfix: show the diff to the partner (via main) BEFORE applying, or tell main the same minute and say why it could not wait.
- Back up before DB changes. Additive only. No deletes without Mohamed's OK (only ZZ-CTRL rows in the test tenant were allowed).
- Nothing may take working access from a real user; if a change would, stop and report the row.
- Do not apply `supabase/pending/*`, do not change any role's access, do not touch FIX-035, do not create request_period_reopen/resolve_period_reopen (FIX-076), do not apply migration 0009.
- Commit as abofhdalaraby@gmail.com / abofhd-alaraby (Vercel blocks other authors). Diffs to the partner: plain `git diff`, no From/Author/Date.
- Every item: measurement + Cairo time + commit + control sample + definition from pg_policies/pg_trigger/pg_get_functiondef. Unmeasured = "غير مقاس". Verdicts: مقبول / مقبول بشرط / مرفوض / غير مؤكد. Unknown commit = "غير مربوط".
- Run `scripts/check-function-grants.sh` after every migration (needs a local psql connection; it failed on a socket in this session, check proacl by hand then).
- Rule: before any guard, inventory every writer (UI, definer functions, edge functions, cron) and test it first.

## Connection
- New Supabase project ref `duturldzxmligtqhnzwx` (eu-central-1 pooler). psql: host aws-1-eu-central-1.pooler.supabase.com port 5432 db postgres user postgres.duturldzxmligtqhnzwx sslmode=require. The DB password was kept in /tmp/dbpw in the previous agent's workspace; ask main for it (do not write it anywhere).
- Role test pattern: `select set_config('request.jwt.claims','{"sub":"<uid>","role":"authenticated"}',true) \gset x` then `set local role authenticated;` ... `rollback;`. service_role: claims `{"role":"service_role"}`.
- Push: to a branch only (never main). The token lives in the vault, never in a URL or chat.
- Vercel: https://nazra-erp-abofhd-alaraby.vercel.app (Hobby; use the `?_vercel_share=` link).

## Test data
Test tenant a0000000-0000-0000-0000-000000000001; second tenant b5e4cdad-474d-45a9-a1ff-16162da5a093; real tenant 9b59cbbf-36d6-498c-97bd-86f0d167ac48 (0 rows, never touch).
Users: admin f8460ec5-42df-4b3e-822c-7e1acb9e1be2; accountant 61f80fbb-3081-4a56-8a67-5c246efb2721; sales (custom role) 342bf2d6-cc17-4fec-b27f-e83c767912ea; warehouse 40d32370-ce7b-40f4-86f4-392690e549bf; hr b0af4b0d-46f7-471b-9be1-54083efd707e; viewer c59020ca-e2ae-4f67-8f1a-5ed3cfb1da8f.
Docs: invoice with posted journal e1e3047f-a687-4d34-b3bf-ef9106c9289b; approved invoice 3d1f43d3-f9c8-4630-98cf-008f47e6f924; posted purchase invoice 2860f261-a9b4-4922-b5f8-1e017cbd11e8; converted quote 68e218e4-8bf0-4b4a-9802-23914d14a0fe.

## Applied migrations (this session, newest last; commits)
- 20261204340000 / 350000 (ffb75c1); 360000 FIX-022 approval_requests insert check, user_roles tenant join, atomic post_purchase_invoice (3dd54c8)
- 370000 FIX-079 part 1: trg_guard_child_lines_posted on 8 item tables (d021a1f)
- 380000 FIX-081: _parent_doc_status whitelist + tenant filter (0d74c4a)
- 390000 FIX-081b: grant _has_posted_journal to service_role, service context (14ba85f)
- 400000 FIX-081c: private.doc_state / private.has_posted_journal, guard uses them, child-tenant check (3db9f3f)
Note: 14ba85f was applied before approval; main accepted it as a regression fix.

## Pending (NOT applied) in supabase/pending/
FIX-070-071_accounting_guards.sql; FIX-079b (freeze approved/pending for non-sales-invoice tables + deferred totals check); FIX-079c (save_* guard, 19dc6db: superseded in part by 081c, partner wants one is_document_frozen(table,id) used everywhere).

## Open items, in order (main's priority)
1. Header-control hole (measured 12:56): save_invoice_with_items lets a sales user create status=completed, payment_status=paid, paid_amount=total with no journal/payment, and created_by from the header; save_quotation_with_items accepts status=converted and total from header (created_by is already auth.uid()). Design: reject protected fields with non-default values, created_by=auth.uid(), tenant=get_current_tenant(), quote total computed from items; completed/paid only through posting functions. Measure as non-admin: same payload fails, normal create works. Also measure effect on customer balance (trigger update_customer_balance_on_invoice, not measured). Pending file + diff first.
2. restore-backup (edge function, service_role key via supabase-js, modes append/upsert/replace on item tables): design a narrow path (dedicated NOLOGIN role in the guard exemption, or a transaction-local flag set after admin check + company name confirmation), one transaction with integrity checks, no selective restore of a posted document, audit log in a separate transaction; runbook line: restore with a posted document fails (23514) until fixed; test restore after any migration on item tables. Real API restore of a small document: not measured.
3. Numbering: quotes via gen_quote_number (MAX of digit-stripped text + 1, no lock, yields QT-2026-20261); quotations/invoices/sales_orders/purchase_orders numbered in the UI (random 3 digits; two invoice generators InvoiceFormDialog.tsx:53 and useDuplicateInvoice.ts:14). Design: counters table (tenant, type, year) with atomic increment, fixed prefix+year, unique(tenant_id, number) on all five (today quotations/invoices/sales_orders/purchase_orders are unique WITHOUT tenant). Measure cross-tenant duplicates first. Test: 5 consecutive quotes in one tenant. Check delivery_notes, purchase_invoices, goods_receipts, credit_notes generators (not read). Audit trigger on quotes like activity_logs.
4. source_type/source_id on journals: 7 'sales_invoice' + 5 'payment' orphan journals (source_id NULL); create-journal edge function (index.ts:246) takes source_type from the request. Design enum/CHECK set by the creating code, source_id NOT NULL after linking orphans (accountant decision).
5. TRUNCATE/TRIGGER/REFERENCES granted to authenticated on all 110 public tables: design the revoke and a default-privileges change, inventory other default grants (ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin is denied). Proposal only.
6. _has_posted_journal filters tenant via get_current_tenant (public version); keep, internal private.* version is used by the guard.
7. FIX-079 reviewer asks: allow-list for frozen states, single is_document_frozen(table,id), deferred commit check, parent delete / TRUNCATE / ledger-adjacent tables (credit note lines, supplier payment allocations, bank/treasury, stock movements).
8. Queue from main: FIX-071 record_supplier_payment package; approval_records and invoices.approval_status; read 0009; UI-only checks inventory (discount limit is UI-only); 143-grant inventory; credit_notes pending migration; FIX-057 code read; snapshot v3; catalog rows FIX-075..080 + P2 naming; re-measure hr/warehouse FIX-035 rows; accountant inserting approval_requests with requested_by=admin (expect 42501).
9. Undecided by Mohamed: who may post purchase invoices / record supplier payments; credit_notes section and money masking; viewer/warehouse reading invoices; warehouse editing price lists; accountant customers create/delete; FIX-076 build vs remove; is `cancelled` frozen; separation of duties.

## Known facts
- Repo .env still points at the LIVE project (ref npw...): do not use; replacing it is a proposed item for main (not done).
- Reports to main in Arabic via agent_message; evidence packages as standalone Arabic .md files.

## FREEZE (main, 12:58:53)
Do NOT change anything in the guard family (guard_child_lines, _parent_doc_status, _has_posted_journal, private.doc_state, private.has_posted_journal) until the partner has read it. Emergency: disable the trigger on the table, do not edit the function. Partner verdict on 14ba85f: docs/review-verdict-14ba85f.md.

## Outage window 12:4x to 12:57 (service_role writes to item tables)
Cause (measured 12:55:17): after d021a1f, service_role had no EXECUTE on _has_posted_journal, so every service_role write to the 8 item tables failed 42501; fixed in 14ba85f at 12:56:04. Logs for that window: NOT AVAILABLE (no access to Postgres or Edge function logs); whether any restore-backup call hit it is غير مقاس.


## Limits of the text-based checks (2026-12-04)
- The scans for "functions that write to sync_logs" and "SECURITY DEFINER writers" are text searches over pg_proc.prosrc (regex), plus catalog joins for triggers, views, policies and cron. They miss dynamic SQL (EXECUTE with built strings), names built at run time, and code outside the database. We rely on them anyway; re-run them after any new function.
- docs/measurement/ui_paths_state_log.sql covers direct status changes and edits on DRAFT documents for 8 tables x 4 roles. It does not cover locked (posted-journal) documents, nor RPC paths (see regression_writers.sql for those).

## Edge function deployment (measured from the repo 2026-12-04)
- The repo has no workflow that deploys edge functions (.github/workflows: ci.yml, ux2a-exit-gate.yml, ux3a-wave1-gate.yml; no `functions deploy`, no SUPABASE_ACCESS_TOKEN). PROJECT_MAP.md section 6 says the 15 functions are deployed by hand with `npx supabase functions deploy`.
- WARNING: supabase/config.toml has project_id = "npwofemokwddtutugmas" (the OLD live project). A `supabase functions deploy` from this repo without an explicit --project-ref for the new project would deploy to the old one. Nobody should run it without checking.
- Whether the Supabase dashboard has a GitHub integration on duturldz is NOT measured (dashboard-only setting).
- Vercel: every push to main deploys the front end to Production (measured earlier). Merging a code branch therefore deploys the front end, not the edge functions.

## FIX-090 release notes (2026-12-04)
- Order: FIX-090 applied and verified first (one real service_role call per endpoint must return true), then the edge code merge, then deploy of the 7 functions, then one UI pass on a payment and on a rate-limited endpoint. Deploying the new code before FIX-090 would make 7 endpoints answer 503 for everyone (service_role has no EXECUTE on check_rate_limit today).
- Rollback of FIX-090 restores the OLD open functions. Move forward with a fix instead of going back.
- Customer balances: atomic_customer_balance_update was never effective (3-argument call against a 2-argument function), so payments never lowered balances. After FIX-090 every payment moves the balance. docs/measurement/balance_divergence.sql measures stored vs history. Invoice insert adds the total through trigger update_customer_balance_on_invoice (so no double move from payments: no trigger on payments touches current_balance; reverse_payment_on_delete ADDS back on payment delete).
- process-payment swallows the error of the balance call ("Don't fail"). Decision pending.

### FIX-090 verification status (2026-12-04 14:33)
- The rate-limit protection rests on three mechanisms: the unique index rate_limits_user_id_endpoint_key (user_id, endpoint), INSERT ... ON CONFLICT DO NOTHING, and SELECT ... FOR UPDATE. Concurrency between two real sessions was NOT measured (all tests ran in one session inside ROLLBACK). Nothing in any release note should be read as "tested under concurrency".
- Customer balances: no automatic change. The balance recompute is a separate explicit procedure for the test tenant only and needs the partner's and the owner's approval of the model; it has not been written as a runnable script and must not be run.
- Catalog item: void_invoice does not touch customers.current_balance (measured in ROLLBACK 14:32: balance 37000.00 before and after voiding an 18500.00 invoice), while invoice INSERT adds the total and DELETE subtracts it. Proposed (not applied): void_invoice subtracts total_amount in the same transaction.

## FIX-090 status (applied to duturldz 2026-12-04 14:38:42, test project only)
Applied and verified. Verified up to 13 concurrent sessions through the pooler; higher concurrency rests on the single-row INSERT ON CONFLICT plus SELECT FOR UPDATE argument, not on measurement.
The pooler rejects more than 15 connections (EMAXCONNSESSION), so 30 truly concurrent sessions were not possible.
The rate limiter is a token bucket: tokens added = floor(elapsed_seconds / window_seconds * max_requests), using clock_timestamp() at function entry, capped at max_requests.
Old function definitions before the apply: check_rate_limit (live, captured 14:24) is in /downloads/rpc-defs-...-LIVE.txt; atomic_customer_balance_update(uuid,numeric) live body was NOT captured before the drop (only its grants are in definer-functions-153.txt, 13:43); the repo copy is supabase/migrations/20260616092639_*.sql and may differ from live.

## FIX-090 caveat 3 (old function definition)
The live definition of atomic_customer_balance_update(uuid,numeric) was not saved before the drop. The only copy left is the migration file in the repository (supabase/migrations/20260616092639_*.sql), and it may differ from the live one. Supporting evidence: the ROLLBACK test before the drop matched the migration's behaviour. Any step forward restores the repository copy; if the live one differed, the difference is lost.
Standing rule: save the live definition before every DROP or REPLACE, every time; whoever skips it stops and asks.

## FIX-092 limits (written down, not fixed)
- Lockout order in verify-totp is check lock, then verify, then register failure: not atomic. A parallel burst can get through up to the limiter's limit (10 requests per window) before the first failure is recorded. Bounded and accepted, but written here.
- Backup-code use is read, filter, write: two parallel requests with the same backup code can both succeed. Not fixed. Needs hashed backup codes consumed atomically (catalog item).
- user_2fa_status view (security_invoker=true) reads user_2fa_settings as the caller; after FIX-092 it returns permission denied to authenticated. Its is_enabled column means "a secret exists", so a pending setup counts as enabled. No code in src uses it (grep). Left alone.
- decrypt_totp_secret and secret_encrypted are a separate item (REVOKE stays in FIX-092). Called as service_role (auth.uid() NULL) the permission check does not raise, because has_role(NULL) is NULL; measured in ROLLBACK, it returned NULL only because secret_encrypted is empty (0 rows).
- Default grants on every public table (TRUNCATE, TRIGGER, REFERENCES for authenticated) are platform defaults and not part of this diff (batch 8).
